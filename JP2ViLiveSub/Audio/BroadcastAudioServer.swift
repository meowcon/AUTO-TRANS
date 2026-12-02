import Foundation
import AVFoundation
import Darwin

final class BroadcastAudioServer {
    var onAudioBuffer: ((AVAudioPCMBuffer, Float) -> Void)?
    var onBroadcastStateChanged: ((Bool) -> Void)?
    var onError: ((String) -> Void)?

    private let serverQueue = DispatchQueue(label: "com.jp2vi.livesub.socketserver", qos: .userInitiated)
    private let decoder = StreamPacketDecoder()
    private let ringDecoder = StreamPacketDecoder()

    private var listenFD: Int32 = -1
    private var activeClientFD: Int32 = -1
    private var isListening: Bool = false
    private var boundSocketPath: String?
    private var ringReadOffset: UInt64 = 0

    private var startedToken: UUID?
    private var stoppedToken: UUID?
    private var ringToken: UUID?
    private var heartbeatTimer: DispatchSourceTimer?

    private var cachedFormat: AVAudioFormat?
    private var cachedSampleRate: Double = 0

    deinit {
        stop()
    }

    func start() {
        serverQueue.async { [weak self] in
            guard let self = self, !self.isListening else { return }

            guard let sockPath = AppGroupConfig.socketPath() else {
                DispatchQueue.main.async {
                    self.onError?("Không tìm thấy App Group container. Nếu sideload bằng Apple ID miễn phí, hãy chuyển sang chế độ Micro / Loa ngoài.")
                }
                return
            }

            self.isListening = true
            self.registerDarwinObservers()
            self.startHeartbeatMonitor()
            self.startSocketAcceptLoop(at: sockPath)
            DarwinNotifier.shared.post(DarwinNotificationName.hostReady)
        }
    }

    func stop() {
        isListening = false
        unregisterDarwinObservers()
        heartbeatTimer?.cancel()
        heartbeatTimer = nil

        let fdToClose = listenFD
        listenFD = -1
        if fdToClose >= 0 {
            Darwin.shutdown(fdToClose, SHUT_RDWR)
            Darwin.close(fdToClose)
        }

        let clientToClose = activeClientFD
        activeClientFD = -1
        if clientToClose >= 0 {
            Darwin.shutdown(clientToClose, SHUT_RDWR)
            Darwin.close(clientToClose)
        }

        if let sockPath = boundSocketPath {
            unlink(sockPath)
            boundSocketPath = nil
        }

        DispatchQueue.main.async { [weak self] in
            self?.onBroadcastStateChanged?(false)
        }
    }

    // MARK: - Socket Listener

    private func startSocketAcceptLoop(at sockPath: String) {
        unlink(sockPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            DispatchQueue.main.async { [weak self] in
                self?.onError?("Không tạo được UNIX socket thu âm hệ thống.")
            }
            return
        }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathCString = sockPath.utf8CString
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)

        guard pathCString.count <= maxPathLen else {
            Darwin.close(fd)
            DispatchQueue.main.async { [weak self] in
                self?.onError?("Đường dẫn socket App Group vượt quá giới hạn \(maxPathLen) bytes.")
            }
            return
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

        let bindResult = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        guard bindResult == 0, Darwin.listen(fd, 4) == 0 else {
            Darwin.close(fd)
            DispatchQueue.main.async { [weak self] in
                self?.onError?("Không thể mở cổng lắng nghe ReplayKit (errno \(errno)).")
            }
            return
        }

        listenFD = fd
        boundSocketPath = sockPath

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            while self.isListening && self.listenFD >= 0 {
                let clientFD = Darwin.accept(fd, nil, nil)
                if clientFD < 0 {
                    if errno == EINTR { continue }
                    break
                }

                var clientNoSigPipe: Int32 = 1
                setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &clientNoSigPipe, socklen_t(MemoryLayout<Int32>.size))

                self.activeClientFD = clientFD
                self.decoder.reset()
                DispatchQueue.main.async {
                    self.onBroadcastStateChanged?(true)
                }

                self.readClientLoop(clientFD: clientFD)

                if self.activeClientFD == clientFD {
                    self.activeClientFD = -1
                }
                Darwin.close(clientFD)
                DispatchQueue.main.async {
                    self.onBroadcastStateChanged?(false)
                }
            }
        }
    }

    private func readClientLoop(clientFD: Int32) {
        var readBuffer = [UInt8](repeating: 0, count: 16_384)
        while isListening && clientFD >= 0 {
            let bytesRead = Darwin.recv(clientFD, &readBuffer, readBuffer.count, 0)
            if bytesRead > 0 {
                let chunk = Data(bytes: readBuffer, count: bytesRead)
                let packets = decoder.append(chunk)
                processDecodedPackets(packets)
            } else if bytesRead == -1 && errno == EINTR {
                continue
            } else {
                break
            }
        }
    }

    // MARK: - Ring File Fallback

    private func readRingFallback() {
        guard let url = AppGroupConfig.ringFileURL(),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        if fileSize < ringReadOffset {
            ringReadOffset = 0
            ringDecoder.reset()
        }
        guard fileSize > ringReadOffset else { return }

        try? handle.seek(toOffset: ringReadOffset)
        let bytesToRead = Int(min(262_144, fileSize - ringReadOffset))
        guard let chunk = try? handle.read(upToCount: bytesToRead), !chunk.isEmpty else {
            return
        }
        ringReadOffset += UInt64(chunk.count)
        let packets = ringDecoder.append(chunk)
        processDecodedPackets(packets)
    }

    private func processDecodedPackets(_ packets: [DecodedAudioPacket]) {
        for packet in packets {
            switch packet.header.packetType {
            case .pcmMonoInt16:
                emitPCMBuffer(
                    data: packet.payload,
                    sampleRate: Double(max(8000, packet.header.sampleRate))
                )
            case .heartbeat:
                let isPaused = packet.payload.first == 1
                DispatchQueue.main.async { [weak self] in
                    self?.onBroadcastStateChanged?(!isPaused)
                }
            case .broadcastStopped:
                DispatchQueue.main.async { [weak self] in
                    self?.onBroadcastStateChanged?(false)
                }
            }
        }
    }

    private func emitPCMBuffer(data: Data, sampleRate: Double) {
        let frameCount = UInt32(data.count / 2)
        guard frameCount > 0 else { return }

        let format: AVAudioFormat
        if let existing = cachedFormat, abs(cachedSampleRate - sampleRate) < 1.0 {
            format = existing
        } else if let created = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: true
        ) {
            cachedFormat = created
            cachedSampleRate = sampleRate
            format = created
        } else {
            return
        }

        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return
        }
        pcmBuffer.frameLength = frameCount

        if let dst = pcmBuffer.int16ChannelData?[0] {
            data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                if let base = raw.baseAddress {
                    memcpy(dst, base, Int(frameCount) * 2)
                }
            }
        }

        let rms = PCMConverter.computeRMS(for: pcmBuffer)
        onAudioBuffer?(pcmBuffer, rms)
    }

    // MARK: - Darwin Notifications & Heartbeat Monitor

    private func registerDarwinObservers() {
        startedToken = DarwinNotifier.shared.addObserver(for: DarwinNotificationName.broadcastStarted) { [weak self] in
            DispatchQueue.main.async {
                self?.onBroadcastStateChanged?(true)
            }
        }
        stoppedToken = DarwinNotifier.shared.addObserver(for: DarwinNotificationName.broadcastStopped) { [weak self] in
            DispatchQueue.main.async {
                self?.onBroadcastStateChanged?(false)
            }
        }
        ringToken = DarwinNotifier.shared.addObserver(for: DarwinNotificationName.ringUpdated) { [weak self] in
            self?.serverQueue.async {
                self?.readRingFallback()
            }
        }
    }

    private func unregisterDarwinObservers() {
        if let token = startedToken {
            DarwinNotifier.shared.removeObserver(for: DarwinNotificationName.broadcastStarted, token: token)
            startedToken = nil
        }
        if let token = stoppedToken {
            DarwinNotifier.shared.removeObserver(for: DarwinNotificationName.broadcastStopped, token: token)
            stoppedToken = nil
        }
        if let token = ringToken {
            DarwinNotifier.shared.removeObserver(for: DarwinNotificationName.ringUpdated, token: token)
            ringToken = nil
        }
    }

    private func startHeartbeatMonitor() {
        let timer = DispatchSource.makeTimerSource(queue: serverQueue)
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5)
        timer.setEventHandler { [weak self] in
            guard let self = self, self.isListening else { return }
            if self.activeClientFD < 0, let snapshot = AppGroupConfig.readStatus() {
                let age = Date().timeIntervalSince1970 - snapshot.timestamp
                let active = snapshot.isActive && age < 3.5
                DispatchQueue.main.async {
                    self.onBroadcastStateChanged?(active)
                }
            }
        }
        timer.resume()
        heartbeatTimer = timer
    }
}
