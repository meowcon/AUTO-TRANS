import Foundation
import SwiftUI
import AVFoundation
import Combine

private final class AudioGateState: @unchecked Sendable {
    private let lock = NSLock()
    private var running: Bool = false
    private var paused: Bool = false
    private var localVideoActive: Bool = false
    private var starting: Bool = false
    private var lastLevelDispatchTime: TimeInterval = 0

    enum BroadcastDecision {
        case forward
        case needsAutoStart
        case drop
    }

    func update(running: Bool, paused: Bool, localVideoActive: Bool, starting: Bool) {
        lock.lock()
        self.running = running
        self.paused = paused
        self.localVideoActive = localVideoActive
        self.starting = starting
        lock.unlock()
    }

    func evaluateBroadcastBuffer() -> BroadcastDecision {
        lock.lock()
        defer { lock.unlock() }
        if localVideoActive || paused { return .drop }
        if running { return .forward }
        if !starting { return .needsAutoStart }
        return .drop
    }

    func shouldForwardMicOrExternal(requireLocalVideo: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if !running || paused { return false }
        if requireLocalVideo && !localVideoActive { return false }
        if !requireLocalVideo && localVideoActive { return false }
        return true
    }

    func shouldPublishAudioLevel(now: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard (now - lastLevelDispatchTime) >= 0.08 else { return false }
        lastLevelDispatchTime = now
        return true
    }
}

@MainActor
final class AppCoordinator: ObservableObject {
    let settings = AppSettings()
    let pipController = PiPSubtitleController()
    let broadcastServer = BroadcastAudioServer()
    let micEngine = MicrophoneCaptureEngine()
    let keepAlivePlayer = BackgroundKeepAlivePlayer()
    nonisolated let speechRecognizer = JapaneseSpeechRecognizer()
    let translationRouter = TranslationRouter()
    let appleTranslationBridge = AppleTranslationBridge()

    @Published var isRunning: Bool = false {
        didSet { syncAudioGate() }
    }
    @Published var isPaused: Bool = false {
        didSet { syncAudioGate() }
    }
    @Published var isBroadcastConnected: Bool = false
    @Published var isLocalVideoCaptureActive: Bool = false {
        didSet { syncAudioGate() }
    }

    @Published var activeVietnamese: String = ""
    @Published var activeJapanese: String = ""
    @Published var activeRomaji: String = ""
    @Published var audioLevel: Float = 0
    @Published var statusMessage: String = "Sẵn sàng dịch lời thoại tiếng Nhật"
    @Published var errorBanner: String?
    @Published var activeEngineBadge: String = "AUTO"
    @Published var history: [SubtitleItem] = []
    @Published var appGroupDiagnostic: AppGroupDiagnostic = AppGroupConfig.diagnostic()
    @Published var isAppInForeground: Bool = true

    private nonisolated let audioGate = AudioGateState()
    private var isStartingSession: Bool = false {
        didSet { syncAudioGate() }
    }
    private let stabilizer = SubtitleStabilizer()
    private var silenceWatchTimer: Timer?
    private var currentPartialTask: Task<Void, Never>?
    private var latestRenderedSequence: Int = 0
    private var sessionStartDate: Date?
    private var clauseStartTime: TimeInterval = 0
    private var cancellables = Set<AnyCancellable>()

    init() {
        activeEngineBadge = settings.translationEngine.shortBadge
        stabilizer.configuration.silenceFlushSeconds = settings.silenceSplitSeconds

        wireCallbacks()
        observeSettingsAndPiP()

        if !AppSettings.isLiteEdition && appGroupDiagnostic.isAvailable {
            broadcastServer.start()
        }

        refreshPiPFrame()
    }

    // MARK: - Wiring

    private func wireCallbacks() {
        pipController.onPlayPauseToggledByUser = { [weak self] shouldPlay in
            guard let self = self else { return }
            self.isPaused = !shouldPlay
            self.statusMessage = self.isPaused ? "Đã tạm dừng dịch phụ đề" : "Đang dịch trực tiếp"
            self.refreshPiPFrame()
        }

        pipController.onPiPStateChanged = { [weak self] active in
            guard let self = self else { return }
            if active && !self.micEngine.isCapturing {
                self.keepAlivePlayer.start()
            }
            self.refreshPiPFrame()
        }

        broadcastServer.onBroadcastStateChanged = { [weak self] connected in
            guard let self = self else { return }
            self.isBroadcastConnected = connected
            if connected {
                self.errorBanner = nil
                if !self.isRunning && !self.isStartingSession && !self.isLocalVideoCaptureActive {
                    Task {
                        await self.startSystemBroadcastSession()
                    }
                }
            } else if self.settings.captureMode == .systemBroadcast && self.isRunning && !self.isLocalVideoCaptureActive {
                self.statusMessage = "Đã ngừng thu âm hệ thống"
            }
            self.refreshPiPFrame()
        }

        broadcastServer.onAudioBuffer = { [weak self] buffer, rms in
            guard let self = self else { return }
            switch self.audioGate.evaluateBroadcastBuffer() {
            case .forward:
                self.speechRecognizer.appendAudioBuffer(buffer, rms: rms)
                self.publishAudioLevelIfThrottled(rms)
            case .needsAutoStart:
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    if !self.isRunning && !self.isStartingSession && !self.isLocalVideoCaptureActive && self.settings.captureMode == .systemBroadcast {
                        await self.startSystemBroadcastSession()
                    }
                }
            case .drop:
                break
            }
        }

        broadcastServer.onError = { [weak self] message in
            self?.errorBanner = message
        }

        micEngine.onAudioBuffer = { [weak self] buffer, rms in
            guard let self = self,
                  self.audioGate.shouldForwardMicOrExternal(requireLocalVideo: false) else {
                return
            }
            self.speechRecognizer.appendAudioBuffer(buffer, rms: rms)
            self.publishAudioLevelIfThrottled(rms)
        }

        micEngine.onError = { [weak self] message in
            self?.errorBanner = message
            self?.isRunning = false
        }

        speechRecognizer.onTranscriptResult = { [weak self] text, isFinal in
            guard let self = self else { return }
            self.handleTranscript(text, isFinal: isFinal)
        }

        speechRecognizer.onSessionRotated = { [weak self] in
            guard let self = self else { return }
            if let action = self.stabilizer.onRecognizerSessionRotated() {
                self.dispatchStabilizerAction(action)
            }
        }

        speechRecognizer.onStatusMessage = { [weak self] message in
            self?.statusMessage = message
        }

        speechRecognizer.onError = { [weak self] message in
            self?.errorBanner = message
        }
    }

    private func observeSettingsAndPiP() {
        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.stabilizer.configuration.silenceFlushSeconds = self.settings.silenceSplitSeconds
                    self.speechRecognizer.updatePreferOnDevice(self.settings.preferOnDeviceSpeech)
                    self.refreshPiPFrame()
                }
            }
            .store(in: &cancellables)

        pipController.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    private func syncAudioGate() {
        audioGate.update(
            running: isRunning,
            paused: isPaused,
            localVideoActive: isLocalVideoCaptureActive,
            starting: isStartingSession
        )
    }

    // MARK: - Session Control

    func startLiveSession() async {
        errorBanner = nil
        isPaused = false
        isLocalVideoCaptureActive = false

        switch settings.captureMode {
        case .systemBroadcast:
            await startSystemBroadcastSession()
        case .microphone:
            await startMicrophoneSession()
        }
    }

    private func startSystemBroadcastSession() async {
        guard !isStartingSession && !isRunning else { return }
        isStartingSession = true
        defer { isStartingSession = false }

        guard !AppSettings.isLiteEdition else {
            settings.captureMode = .microphone
            isStartingSession = false
            await startMicrophoneSession()
            return
        }

        appGroupDiagnostic = AppGroupConfig.diagnostic()
        guard appGroupDiagnostic.isAvailable else {
            errorBanner = "Không tìm thấy App Group (thường do sideload bằng Apple ID miễn phí). Bạn có thể chuyển ngay sang chế độ Micro / Loa ngoài."
            return
        }

        broadcastServer.start()
        if !micEngine.isCapturing {
            keepAlivePlayer.start()
        }

        let speechStarted = await speechRecognizer.start(preferOnDevice: settings.preferOnDeviceSpeech)
        guard speechStarted else { return }

        beginRecognitionTracking(
            message: isBroadcastConnected
                ? "Đang nhận dạng & dịch âm thanh hệ thống..."
                : "Đang chờ bạn nhấn 'Bắt đầu thu âm thanh hệ thống'..."
        )
    }

    private func startMicrophoneSession() async {
        guard !isStartingSession && !isRunning else { return }
        isStartingSession = true
        defer { isStartingSession = false }

        // Stop silent .playback loop before starting .playAndRecord AVAudioEngine
        // so AVAudioSession category is not overwritten back to playback-only.
        keepAlivePlayer.stop()
        micEngine.stop()

        let speechStarted = await speechRecognizer.start(preferOnDevice: settings.preferOnDeviceSpeech)
        guard speechStarted else { return }

        let micStarted = await micEngine.start()
        guard micStarted else {
            speechRecognizer.stop()
            return
        }

        beginRecognitionTracking(message: "Đang nghe tiếng Nhật qua Micro...")
    }

    func startLocalVideoSpeechCapture() async -> Bool {
        guard !isStartingSession else { return false }
        isStartingSession = true
        defer { isStartingSession = false }

        errorBanner = nil
        isPaused = false
        micEngine.stop()
        isLocalVideoCaptureActive = true
        keepAlivePlayer.ensureActiveForPlayback()

        let speechStarted = await speechRecognizer.start(preferOnDevice: settings.preferOnDeviceSpeech)
        guard speechStarted else {
            isLocalVideoCaptureActive = false
            return false
        }

        beginRecognitionTracking(message: "Đang tách & dịch lời thoại trực tiếp từ video...")
        return true
    }

    func stopLocalVideoSpeechCapture() {
        guard isLocalVideoCaptureActive else { return }
        isLocalVideoCaptureActive = false
        stopLiveSession()
    }

    nonisolated func feedExternalAudioBuffer(_ buffer: AVAudioPCMBuffer, rms: Float) {
        guard audioGate.shouldForwardMicOrExternal(requireLocalVideo: true) else { return }
        speechRecognizer.appendAudioBuffer(buffer, rms: rms)
        publishAudioLevelIfThrottled(rms)
    }

    func stopLiveSession() {
        silenceWatchTimer?.invalidate()
        silenceWatchTimer = nil
        currentPartialTask?.cancel()
        currentPartialTask = nil

        if let leftover = stabilizer.onRecognizerSessionRotated() {
            dispatchStabilizerAction(leftover)
        }
        stabilizer.reset()

        micEngine.stop()
        speechRecognizer.stop()
        if !pipController.isPiPActive {
            keepAlivePlayer.stop()
        }

        isRunning = false
        isPaused = false
        isLocalVideoCaptureActive = false
        audioLevel = 0
        statusMessage = "Đã dừng nhận dạng"
        refreshPiPFrame()
    }

    func togglePause() {
        isPaused.toggle()
        statusMessage = isPaused ? "Đã tạm dừng dịch" : "Đang dịch trực tiếp"
        if isPaused {
            audioLevel = 0
        }
        refreshPiPFrame()
    }

    func startPiP() {
        if !micEngine.isCapturing {
            keepAlivePlayer.start()
        }
        pipController.startPiP(withInitialState: makeRenderState())
        if !isRunning && !isStartingSession && settings.captureMode == .systemBroadcast && !AppSettings.isLiteEdition {
            Task {
                await startSystemBroadcastSession()
            }
        }
    }

    func stopPiP() {
        pipController.stopPiP()
        if !isRunning {
            keepAlivePlayer.stop()
        }
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isAppInForeground = true
            Task {
                await appleTranslationBridge.refreshAvailability()
            }
            if (isRunning || pipController.isPiPActive) && !micEngine.isCapturing {
                keepAlivePlayer.ensureActiveForPlayback()
            }
        case .inactive:
            break
        case .background:
            isAppInForeground = false
            if (isRunning || pipController.isPiPActive) && !micEngine.isCapturing {
                keepAlivePlayer.ensureActiveForPlayback()
            }
        @unknown default:
            break
        }
    }

    func clearHistory() {
        history.removeAll()
        translationRouter.clearContextAndCache()
        activeJapanese = ""
        activeRomaji = ""
        activeVietnamese = ""
        refreshPiPFrame()
    }

    func translateManualSample(_ japaneseSample: String = "今日の天気はとてもいいですね。これから日本のアニメを見ましょう！") async {
        errorBanner = nil
        let clean = japaneseSample.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        activeJapanese = clean
        activeRomaji = JapaneseRomajiConverter.toRomaji(clean)
        activeVietnamese = "Đang dịch thử..."
        refreshPiPFrame()

        do {
            let result = try await translationRouter.translate(
                japanese: clean,
                settings: settings,
                appleBridge: appleTranslationBridge,
                isAppInForeground: isAppInForeground,
                isFinalCommit: true
            )
            activeVietnamese = result.vietnamese
            activeEngineBadge = result.engineBadge
            let nowElapsed = Date().timeIntervalSince(sessionStartDate ?? Date())
            history.append(
                SubtitleItem(
                    startTime: nowElapsed,
                    endTime: nowElapsed + 3.0,
                    japaneseText: clean,
                    romajiText: activeRomaji,
                    vietnameseText: result.vietnamese,
                    isFinal: true,
                    engineName: result.engineBadge
                )
            )
            statusMessage = "Dịch thử thành công (\(result.engineBadge))"
            refreshPiPFrame()
        } catch {
            errorBanner = error.localizedDescription
            activeVietnamese = "Lỗi dịch thử: \(error.localizedDescription)"
            refreshPiPFrame()
        }
    }

    func testSelectedEngineConnection() async -> String {
        do {
            let output = try await translationRouter.translate(
                japanese: "こんにちは、テストです。",
                settings: settings,
                appleBridge: appleTranslationBridge,
                isAppInForeground: isAppInForeground,
                isFinalCommit: false
            )
            return "Thành công (\(output.engineBadge)): \"\(output.vietnamese)\""
        } catch {
            return "Thất bại: \(error.localizedDescription)"
        }
    }

    // MARK: - Internal Audio / Speech / Translation Pipeline

    private func beginRecognitionTracking(message: String) {
        stabilizer.reset()
        sessionStartDate = Date()
        clauseStartTime = 0
        latestRenderedSequence = 0
        isRunning = true
        statusMessage = message
        startSilenceWatchTimer()
        refreshPiPFrame()
    }

    nonisolated private func publishAudioLevelIfThrottled(_ rms: Float) {
        let now = Date().timeIntervalSince1970
        guard audioGate.shouldPublishAudioLevel(now: now) else { return }
        Task { @MainActor [weak self] in
            guard let self = self, !self.isPaused else { return }
            self.audioLevel = rms
            if self.pipController.isPiPActive && self.activeVietnamese.isEmpty {
                self.refreshPiPFrame()
            }
        }
    }

    private func handleTranscript(_ fullText: String, isFinal: Bool) {
        guard isRunning, !isPaused else { return }
        let actions = stabilizer.processTranscript(fullText, isFinal: isFinal, now: Date())
        for action in actions {
            dispatchStabilizerAction(action)
        }
    }

    private func startSilenceWatchTimer() {
        silenceWatchTimer?.invalidate()
        silenceWatchTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.isRunning, !self.isPaused else { return }
                if let action = self.stabilizer.checkSilenceFlush(now: Date()) {
                    self.dispatchStabilizerAction(action)
                }
            }
        }
    }

    private func dispatchStabilizerAction(_ action: StabilizerAction) {
        switch action {
        case .translatePartial(let text, let sequence):
            activeJapanese = text
            if settings.displayMode == .trilingualWithRomaji {
                activeRomaji = JapaneseRomajiConverter.toRomaji(text)
            }
            refreshPiPFrame()

            currentPartialTask?.cancel()
            currentPartialTask = Task { [weak self] in
                guard let self = self else { return }
                do {
                    let result = try await self.translationRouter.translate(
                        japanese: text,
                        settings: self.settings,
                        appleBridge: self.appleTranslationBridge,
                        isAppInForeground: self.isAppInForeground,
                        isFinalCommit: false
                    )
                    guard !Task.isCancelled,
                          sequence >= self.latestRenderedSequence,
                          !self.isPaused else {
                        return
                    }
                    self.latestRenderedSequence = sequence
                    self.activeVietnamese = result.vietnamese
                    self.activeEngineBadge = result.engineBadge
                    self.refreshPiPFrame()
                } catch is CancellationError {
                    return
                } catch {
                    // Keep last stable text on transient partial errors
                }
            }

        case .commitSegment(let japanese, let sequence):
            let startOffset = clauseStartTime
            let endOffset = max(startOffset + 0.8, Date().timeIntervalSince(sessionStartDate ?? Date()))
            clauseStartTime = endOffset

            let romaji = JapaneseRomajiConverter.toRomaji(japanese)
            activeJapanese = japanese
            activeRomaji = romaji

            let itemID = UUID()
            let placeholder = SubtitleItem(
                id: itemID,
                startTime: startOffset,
                endTime: endOffset,
                japaneseText: japanese,
                romajiText: romaji,
                vietnameseText: "...",
                isFinal: true,
                engineName: activeEngineBadge
            )
            history.append(placeholder)
            if history.count > 1000 {
                history.removeFirst(history.count - 1000)
            }
            refreshPiPFrame()

            Task { [weak self] in
                guard let self = self else { return }
                do {
                    let result = try await self.translationRouter.translate(
                        japanese: japanese,
                        settings: self.settings,
                        appleBridge: self.appleTranslationBridge,
                        isAppInForeground: self.isAppInForeground,
                        isFinalCommit: true
                    )
                    self.updateHistoryItem(
                        id: itemID,
                        vietnamese: result.vietnamese,
                        engineName: result.engineBadge
                    )
                    if sequence >= self.latestRenderedSequence {
                        self.latestRenderedSequence = sequence
                        self.activeJapanese = japanese
                        self.activeRomaji = romaji
                        self.activeVietnamese = result.vietnamese
                        self.activeEngineBadge = result.engineBadge
                        self.errorBanner = nil
                        self.refreshPiPFrame()
                    }
                } catch {
                    self.updateHistoryItem(
                        id: itemID,
                        vietnamese: "[Lỗi dịch] \(japanese)",
                        engineName: "ERR"
                    )
                    self.errorBanner = error.localizedDescription
                }
            }
        }
    }

    private func updateHistoryItem(id: UUID, vietnamese: String, engineName: String) {
        guard let idx = history.firstIndex(where: { $0.id == id }) else { return }
        let old = history[idx]
        history[idx] = SubtitleItem(
            id: old.id,
            startTime: old.startTime,
            endTime: old.endTime,
            createdAt: old.createdAt,
            japaneseText: old.japaneseText,
            romajiText: old.romajiText,
            vietnameseText: vietnamese,
            isFinal: true,
            engineName: engineName
        )
    }

    func makeRenderState() -> SubtitleRenderState {
        SubtitleRenderState(
            vietnameseText: activeVietnamese.isEmpty
                ? "JP2Vi Sub sẵn sàng — Hãy phát video tiếng Nhật"
                : activeVietnamese,
            japaneseText: activeJapanese,
            romajiText: activeRomaji,
            displayMode: settings.displayMode,
            theme: settings.theme,
            fontSizeScale: settings.fontSizeScale,
            backgroundOpacity: settings.backgroundOpacity,
            canvasSize: settings.pipAspectPreset.pixelSize,
            isListening: isRunning,
            isPaused: isPaused,
            isBroadcastConnected: isBroadcastConnected,
            audioLevel: audioLevel,
            engineBadge: activeEngineBadge
        )
    }

    func refreshPiPFrame() {
        pipController.render(state: makeRenderState())
    }
}
