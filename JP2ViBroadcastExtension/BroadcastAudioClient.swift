import Foundation
import Darwin

final class BroadcastAudioClient {
    private let queue = DispatchQueue(label: "com.jp2vi.broadcast.ipc", qos: .userInitiated)
    private var socketFD: Int32 = -1
    private var lastConnectAttempt: TimeInterval = 0
    private var consecutiveSocketFailures: Int = 0
    private var lastStatusWriteTime: TimeInterval = 0
    private var packetsSent: UInt64 = 0
    private var lastSampleRate: UInt32 = 44100
    private var lastRMS: Float = 0
    private var currentTransport: String = "socket"
    private var isStarted: Bool = false

    private let maxRingFileBytes: UInt64 = 524_288

    func start(sampleRate: UInt32 = 44100) {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.isStarted = true
            self.packetsSent = 0
            self.lastSampleRate = sampleRate
            self.consecutiveSocketFailures = 0
            self.lastConnectAttempt = 0
            _ = self.connectSocketIfNeeded(force: true)
            self.writeStatusIfNeeded(force: true, isActive: true)
            DarwinNotifier.shared.post(DarwinNotificationName.broadcastStarted)
        }
    }

    func sendAudio(pcmData: Data, sampleRate: UInt32, isMic: Bool, rms: Float) {
        guard !pcmData.isEmpty else { return }
        queue.async { [weak self] in
            guard let self = self, self.isStarted else { return }
            self.lastSampleRate = sampleRate
            self.lastRMS = rms

            let flags: AudioPacketFlags = isMic ? [.micAudio] : []
            let packet = AudioPacketFraming.encodePacket(
                type: .pcmMonoInt16,
                flags: flags,
                sampleRate: sampleRate,
                channels: 1,
                payload: pcmData
            )

            if self.sendOverSocket(packet) {
                self.currentTransport = "socket"
                self.consecutiveSocketFailures = 0
                self.packetsSent &+= 1
            } else {
                self.consecutiveSocketFailures += 1
                if self.consecutiveSocketFailures >= 3 {
                    self.writeToRingFallback(packet)
                    self.currentTransport = "ring"
                    self.packetsSent &+= 1
                }
            }

            self.writeStatusIfNeeded(force: false, isActive: true)
        }
    }

    func sendHeartbeat(paused: Bool) {
        queue.async { [weak self] in
            guard let self = self, self.isStarted else { return }
            let stateByte: UInt8 = paused ? 1 : 0
            let packet = AudioPacketFraming.encodePacket(
                type: .heartbeat,
                flags: [],
                sampleRate: self.lastSampleRate,
                channels: 1,
                payload: Data([stateByte])
            )
            _ = self.sendOverSocket(packet)
            self.writeStatusIfNeeded(force: true, isActive: !paused)
        }
    }

    func stop() {
        queue.sync {
            guard self.isStarted else { return }
            self.isStarted = false

            let stopPacket = AudioPacketFraming.encodePacket(
                type: .broadcastStopped,
                flags: [],
                sampleRate: self.lastSampleRate,
                channels: 1,
                payload: Data()
            )
            _ = self.sendOverSocket(stopPacket)
            self.closeSocket()
            self.writeStatusIfNeeded(force: true, isActive: false)
            DarwinNotifier.shared.post(DarwinNotificationName.broadcastStopped)
        }
    }

    // MARK: - UNIX Domain Socket Transport

    @discardableResult
    private func connectSocketIfNeeded(force: Bool = false) -> Bool {
        if socketFD >= 0 {
            return true
        }

        let now = Date().timeIntervalSince1970
        if !force && (now - lastConnectAttempt) < 0.5 {
            return false
        }
        lastConnectAttempt = now

        guard let sockPath = AppGroupConfig.socketPath() else {
            return false
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }

        // Prevent SIGPIPE from terminating the Broadcast Extension when host disconnects
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        // Non-blocking send timeout so IPC never stalls ReplayKit's audio queue
        var sendTimeout = timeval(tv_sec: 0, tv_usec: 150_000)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &sendTimeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathCString = sockPath.utf8CString
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)

        guard pathCString.count <= maxPathLen else {
            Darwin.close(fd)
            return false
        }

        withUnsafeMutablePointer(to: &addr.sun_path) { sunPathPtr in
            sunPathPtr.withMemoryRebound(to: CChar.self, capacity: maxPathLen) { dest in
                pathCString.withUnsafeBufferPointer { src in
                    if let base = src.baseAddress {
                        memcpy(dest, base, src.count)
                    }
                }
            }
        }

        let connectResult = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        if connectResult == 0 {
            socketFD = fd
            return true
        } else {
            Darwin.close(fd)
            return false
        }
    }

    private func sendOverSocket(_ data: Data) -> Bool {
        guard connectSocketIfNeeded() else { return false }
        let fd = socketFD
        guard fd >= 0 else { return false }

        var totalSent = 0
        let totalCount = data.count

        let success = data.withUnsafeBytes { (rawBuffer: UnsafeRawBufferPointer) -> Bool in
            guard let basePtr = rawBuffer.baseAddress else { return false }
            while totalSent < totalCount {
                let ptr = basePtr.advanced(by: totalSent)
                let written = Darwin.send(fd, ptr, totalCount - totalSent, 0)
                if written > 0 {
                    totalSent += written
                } else if written == -1 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }

        if !success {
            closeSocket()
        }
        return success
    }

    private func closeSocket() {
        if socketFD >= 0 {
            Darwin.close(socketFD)
            socketFD = -1
        }
    }

    // MARK: - Ring File Fallback

    private func writeToRingFallback(_ packet: Data) {
        guard let url = AppGroupConfig.ringFileURL() else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }

        guard let handle = try? FileHandle(forUpdating: url) else { return }
        defer { try? handle.close() }

        let currentSize = (try? handle.seekToEnd()) ?? 0
        if currentSize + UInt64(packet.count) > maxRingFileBytes {
            try? handle.truncate(atOffset: 0)
            try? handle.seek(toOffset: 0)
        }
        try? handle.write(contentsOf: packet)
        DarwinNotifier.shared.post(DarwinNotificationName.ringUpdated)
    }

    // MARK: - Heartbeat Snapshot

    private func writeStatusIfNeeded(force: Bool, isActive: Bool) {
        let now = Date().timeIntervalSince1970
        guard force || (now - lastStatusWriteTime) >= 1.0 else { return }
        lastStatusWriteTime = now

        let snapshot = BroadcastStatusSnapshot(
            isActive: isActive,
            timestamp: now,
            sampleRate: lastSampleRate,
            packetsSent: packetsSent,
            rmsLevel: lastRMS,
            transport: currentTransport,
            errorMessage: nil
        )
        AppGroupConfig.writeStatus(snapshot)
    }
}
