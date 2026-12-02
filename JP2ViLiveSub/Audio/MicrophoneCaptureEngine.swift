import Foundation
import AVFoundation

final class MicrophoneCaptureEngine {
    var onAudioBuffer: ((AVAudioPCMBuffer, Float) -> Void)?
    var onError: ((String) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var configObserver: NSObjectProtocol?
    private(set) var isCapturing: Bool = false

    deinit {
        stop()
    }

    static func requestPermission() async -> Bool {
        let status = AVAudioApplication.shared.recordPermission
        switch status {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await AVAudioApplication.requestRecordPermission()
        @unknown default:
            return false
        }
    }

    func start() async -> Bool {
        if isCapturing { return true }

        let granted = await Self.requestPermission()
        guard granted else {
            await MainActor.run {
                self.onError?("Chưa cấp quyền Micro. Vào Cài đặt > JP2Vi Sub để bật Micro.")
            }
            return false
        }

        return startEngineInternal()
    }

    private func startEngineInternal() -> Bool {
        stop()

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP]
            )
            try session.setActive(true, options: [])

            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)

            guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
                onError?("Không tìm thấy đầu vào âm thanh khả dụng trên thiết bị.")
                return false
            }

            inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
                guard let self = self, self.isCapturing else { return }
                let rms = PCMConverter.computeRMS(for: buffer)
                self.onAudioBuffer?(buffer, rms)
            }

            engine.prepare()
            try engine.start()

            self.audioEngine = engine
            self.isCapturing = true
            registerConfigChangeObserver()
            return true
        } catch {
            onError?("Không thể khởi động Micro: \(error.localizedDescription)")
            stop()
            return false
        }
    }

    func stop() {
        isCapturing = false
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }
    }

    private func registerConfigChangeObserver() {
        guard let engine = audioEngine else { return }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.isCapturing else { return }
            _ = self.startEngineInternal()
        }
    }
}
