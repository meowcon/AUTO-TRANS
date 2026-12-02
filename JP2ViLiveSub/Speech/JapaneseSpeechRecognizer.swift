import Foundation
import Speech
import AVFoundation

struct SpeechDiagnostic {
    let authorizationStatus: SFSpeechRecognizerAuthorizationStatus
    let isAvailable: Bool
    let supportsOnDevice: Bool
}

/// Manages continuous Japanese (`ja-JP`) live speech recognition with thread-safe
/// audio buffer feeding and seamless 48-second session rotation to bypass Apple's
/// 1-minute per-task recognition limit.
final class JapaneseSpeechRecognizer: @unchecked Sendable {
    var onTranscriptResult: ((String, Bool) -> Void)?
    var onSessionRotated: (() -> Void)?
    var onStatusMessage: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let locale = Locale(identifier: "ja-JP")
    private let stateLock = NSLock()

    private var speechRecognizer: SFSpeechRecognizer?
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var activeTask: SFSpeechRecognitionTask?

    private var isRunning: Bool = false
    private var preferOnDevice: Bool = true
    private var sessionGeneration: Int = 0
    private var sessionStartedAt: Date = Date()
    private var lastAudioActivityAt: Date = Date()

    private var rotationTimer: DispatchSourceTimer?
    private let timerQueue = DispatchQueue(label: "com.jp2vi.livesub.speechtimer", qos: .utility)

    deinit {
        stop()
    }

    static func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    static func diagnostic() -> SpeechDiagnostic {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))
        return SpeechDiagnostic(
            authorizationStatus: SFSpeechRecognizer.authorizationStatus(),
            isAvailable: recognizer?.isAvailable ?? false,
            supportsOnDevice: recognizer?.supportsOnDeviceRecognition ?? false
        )
    }

    func start(preferOnDevice: Bool) async -> Bool {
        let auth = await Self.requestAuthorization()
        guard auth == .authorized else {
            await MainActor.run {
                self.onError?("Chưa cấp quyền Nhận dạng Giọng nói (Speech Recognition). Vào Cài đặt iOS để cấp quyền.")
            }
            return false
        }

        let recognizer = SFSpeechRecognizer(locale: locale)
        guard let recognizer = recognizer else {
            await MainActor.run {
                self.onError?("Thiết bị không hỗ trợ nhận dạng tiếng Nhật (ja-JP).")
            }
            return false
        }

        configureStartingState(recognizer: recognizer, preferOnDevice: preferOnDevice)

        startNewRecognitionSession(notifyRotation: false)
        startRotationWatchdog()
        return true
    }

    private func configureStartingState(recognizer: SFSpeechRecognizer, preferOnDevice: Bool) {
        stateLock.lock()
        defer { stateLock.unlock() }
        self.speechRecognizer = recognizer
        self.preferOnDevice = preferOnDevice
        self.isRunning = true
        self.lastAudioActivityAt = Date()
    }

    func updatePreferOnDevice(_ prefer: Bool) {
        stateLock.lock()
        let changed = self.preferOnDevice != prefer
        self.preferOnDevice = prefer
        let running = self.isRunning
        stateLock.unlock()

        if changed && running {
            rotateSession(reason: "Cập nhật chế độ nhận dạng")
        }
    }

    func appendAudioBuffer(_ buffer: AVAudioPCMBuffer, rms: Float) {
        stateLock.lock()
        let request = activeRequest
        let running = isRunning
        if rms > 0.012 {
            lastAudioActivityAt = Date()
        }
        stateLock.unlock()

        guard running, let request = request else { return }
        request.append(buffer)
    }

    func stop() {
        rotationTimer?.cancel()
        rotationTimer = nil

        stateLock.lock()
        isRunning = false
        sessionGeneration += 1
        let req = activeRequest
        let task = activeTask
        activeRequest = nil
        activeTask = nil
        stateLock.unlock()

        req?.endAudio()
        task?.cancel()
    }

    // MARK: - Session Management & 48s Hot-Swap Rotation

    private func startNewRecognitionSession(notifyRotation: Bool) {
        stateLock.lock()
        guard isRunning, let recognizer = speechRecognizer else {
            stateLock.unlock()
            return
        }

        sessionGeneration += 1
        let myGeneration = sessionGeneration
        sessionStartedAt = Date()

        let previousRequest = activeRequest
        let previousTask = activeTask

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if #available(iOS 16.0, *) {
            request.addsPunctuation = true
        }
        if preferOnDevice && recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        activeRequest = request
        stateLock.unlock()

        if notifyRotation {
            DispatchQueue.main.async { [weak self] in
                self?.onSessionRotated?()
            }
        }

        // Gracefully close old session after swapping activeRequest so incoming audio is never dropped
        previousRequest?.endAudio()
        previousTask?.finish()

        let newTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }

            self.stateLock.lock()
            let stillActiveGeneration = self.isRunning && (self.sessionGeneration == myGeneration)
            self.stateLock.unlock()

            guard stillActiveGeneration else { return }

            if let result = result {
                let text = result.bestTranscription.formattedString
                let isFinal = result.isFinal
                DispatchQueue.main.async {
                    self.onTranscriptResult?(text, isFinal)
                }

                if isFinal {
                    self.rotateSession(reason: "Hoàn tất đoạn")
                    return
                }
            }

            if let error = error {
                let nsError = error as NSError
                // Ignore harmless cancellation codes during manual rotation
                if nsError.domain == "kLSRErrorDomain" && (nsError.code == 301 || nsError.code == 216) {
                    return
                }

                self.scheduleRestartAfterError(generation: myGeneration, message: nsError.localizedDescription)
            }
        }

        stateLock.lock()
        if isRunning && sessionGeneration == myGeneration {
            activeTask = newTask
        } else {
            newTask.cancel()
        }
        stateLock.unlock()
    }

    private func rotateSession(reason: String) {
        stateLock.lock()
        let running = isRunning
        stateLock.unlock()
        guard running else { return }

        DispatchQueue.main.async { [weak self] in
            self?.onStatusMessage?(reason)
        }
        startNewRecognitionSession(notifyRotation: true)
    }

    private func scheduleRestartAfterError(generation: Int, message: String) {
        timerQueue.asyncAfter(deadline: .now() + 0.30) { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let shouldRestart = self.isRunning && self.sessionGeneration == generation
            self.stateLock.unlock()

            guard shouldRestart else { return }
            DispatchQueue.main.async {
                self.onStatusMessage?("Tự kết nối lại nhận dạng (\(message))")
            }
            self.startNewRecognitionSession(notifyRotation: true)
        }
    }

    private func startRotationWatchdog() {
        rotationTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let running = self.isRunning
            let sessionAge = Date().timeIntervalSince(self.sessionStartedAt)
            let silenceAge = Date().timeIntervalSince(self.lastAudioActivityAt)
            self.stateLock.unlock()

            guard running else { return }

            // Proactively rotate before Apple's 60-second limit:
            // - At 35s+ if a natural 0.75s pause occurs
            // - Hard rotate at 48s regardless
            if sessionAge >= 48.0 || (sessionAge >= 35.0 && silenceAge >= 0.75) {
                self.rotateSession(reason: "Làm mới phiên nghe liên tục")
            }
        }
        timer.resume()
        rotationTimer = timer
    }
}
