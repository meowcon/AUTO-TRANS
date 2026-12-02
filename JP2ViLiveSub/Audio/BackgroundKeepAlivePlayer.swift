import Foundation
import AVFoundation

/// Loops an in-memory 1-second silent WAV track via `AVAudioPlayer` with `.mixWithOthers`
/// so iOS keeps the host app alive in the background for live Picture-in-Picture
/// subtitle rendering and continuous speech recognition while other video apps play.
final class BackgroundKeepAlivePlayer {
    private var audioPlayer: AVAudioPlayer?
    private var interruptionObserver: NSObjectProtocol?
    private(set) var isRunning: Bool = false

    deinit {
        stop()
    }

    func start() {
        guard !isRunning else { return }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: [])

            let silentWav = Self.buildSilentWavData(sampleRate: 16_000, durationSeconds: 1)
            let player = try AVAudioPlayer(data: silentWav)
            player.numberOfLoops = -1
            player.volume = 0.0
            player.prepareToPlay()
            player.play()

            self.audioPlayer = player
            self.isRunning = true
            registerInterruptionObserver()
        } catch {
            self.isRunning = false
        }
    }

    func ensureActiveForPlayback() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true, options: [])
        if isRunning, let player = audioPlayer, !player.isPlaying {
            player.play()
        }
    }

    func stop() {
        isRunning = false
        audioPlayer?.stop()
        audioPlayer = nil
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }
    }

    private func registerInterruptionObserver() {
        if let existing = interruptionObserver {
            NotificationCenter.default.removeObserver(existing)
        }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self = self, self.isRunning,
                  let userInfo = notification.userInfo,
                  let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }

            if type == .ended {
                self.ensureActiveForPlayback()
            }
        }
    }

    static func buildSilentWavData(sampleRate: UInt32, durationSeconds: Int) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let numSamples = Int(sampleRate) * max(1, durationSeconds)
        let dataSize = UInt32(numSamples * Int(channels) * Int(bitsPerSample / 8))
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let riffChunkSize = UInt32(36) + dataSize

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: "RIFF".utf8)
        data.appendUInt32LE(riffChunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.appendUInt32LE(16) // PCM fmt chunk size
        data.appendUInt16LE(1)  // PCM format tag
        data.appendUInt16LE(channels)
        data.appendUInt32LE(sampleRate)
        data.appendUInt32LE(byteRate)
        data.appendUInt16LE(blockAlign)
        data.appendUInt16LE(bitsPerSample)
        data.append(contentsOf: "data".utf8)
        data.appendUInt32LE(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}
