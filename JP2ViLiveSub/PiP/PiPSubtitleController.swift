import Foundation
import UIKit
import AVKit
import AVFoundation
import CoreMedia
import Combine

private final class AtomicBoolBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool = false

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

@MainActor
final class PiPSubtitleController: NSObject, ObservableObject {
    let displayLayer = AVSampleBufferDisplayLayer()

    @Published private(set) var isPiPSupported: Bool = AVPictureInPictureController.isPictureInPictureSupported()
    @Published private(set) var isPiPPossible: Bool = false
    @Published private(set) var isPiPActive: Bool = false
    @Published var isPlaybackPaused: Bool = false {
        didSet {
            pausedBox.set(isPlaybackPaused)
        }
    }
    @Published var lastPiPError: String?

    var onPlayPauseToggledByUser: ((Bool) -> Void)?
    var onPiPStateChanged: ((Bool) -> Void)?

    private var pipController: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var activeObservation: NSKeyValueObservation?
    private var heartbeatTimer: Timer?
    private let pausedBox = AtomicBoolBox()

    private let renderer = SubtitleFrameRenderer()
    private var latestState: SubtitleRenderState?

    override init() {
        super.init()
        configureDisplayLayer()
        setupPiPController()
    }

    deinit {
        heartbeatTimer?.invalidate()
        possibleObservation?.invalidate()
        activeObservation?.invalidate()
    }

    private func configureDisplayLayer() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.clear.cgColor
    }

    func setupPiPController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPiPSupported = false
            return
        }
        isPiPSupported = true

        guard pipController == nil else { return }

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true

        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            Task { @MainActor in
                self?.isPiPPossible = ctrl.isPictureInPicturePossible
            }
        }

        activeObservation = controller.observe(\.isPictureInPictureActive, options: [.initial, .new]) { [weak self] ctrl, _ in
            Task { @MainActor in
                let active = ctrl.isPictureInPictureActive
                self?.isPiPActive = active
                self?.onPiPStateChanged?(active)
            }
        }

        self.pipController = controller
    }

    func render(state: SubtitleRenderState) {
        latestState = state
        if isPlaybackPaused != state.isPaused {
            isPlaybackPaused = state.isPaused
            pipController?.invalidatePlaybackState()
        }
        enqueueFrame(state: state)
    }

    func startPiP(withInitialState state: SubtitleRenderState) {
        lastPiPError = nil
        latestState = state
        enqueueFrame(state: state)
        startHeartbeatIfNeeded()

        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            lastPiPError = "Thiết bị hiện tại không hỗ trợ Picture-in-Picture."
            return
        }

        setupPiPController()

        guard let controller = pipController else {
            lastPiPError = "Không khởi tạo được trình điều khiển PiP."
            return
        }

        if controller.isPictureInPictureActive {
            return
        }

        if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
        } else {
            // Enqueue one more frame and try shortly once layer attaches cleanly
            enqueueFrame(state: state)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self = self, let ctrl = self.pipController else { return }
                if ctrl.isPictureInPicturePossible {
                    ctrl.startPictureInPicture()
                } else {
                    self.lastPiPError = "PiP chưa sẵn sàng (kiểm tra Cài đặt iOS > Cài đặt chung > Hình trong hình)."
                }
            }
        }
    }

    func stopPiP() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        if let controller = pipController, controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        }
    }

    private func startHeartbeatIfNeeded() {
        guard heartbeatTimer == nil else { return }
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let state = self.latestState else { return }
                if self.isPiPActive {
                    self.enqueueFrame(state: state)
                }
            }
        }
    }

    private func enqueueFrame(state: SubtitleRenderState) {
        guard let sampleBuffer = renderer.makeSampleBuffer(for: state) else { return }
        let sampleRenderer = displayLayer.sampleBufferRenderer
        if sampleRenderer.status == .failed || sampleRenderer.requiresFlushToResumeDecoding {
            sampleRenderer.flush()
        }
        sampleRenderer.enqueue(sampleBuffer)
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PiPSubtitleController: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor in
            self.lastPiPError = nil
            self.startHeartbeatIfNeeded()
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor in
            self.isPiPActive = true
            self.onPiPStateChanged?(true)
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor in
            self.isPiPActive = false
            self.lastPiPError = "Không thể mở PiP: \(error.localizedDescription)"
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        Task { @MainActor in
            self.isPiPActive = false
            self.heartbeatTimer?.invalidate()
            self.heartbeatTimer = nil
            self.onPiPStateChanged?(false)
        }
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

extension PiPSubtitleController: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        Task { @MainActor in
            self.isPlaybackPaused = !playing
            self.pipController?.invalidatePlaybackState()
            self.onPlayPauseToggledByUser?(playing)
        }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        pausedBox.get()
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        // Aspect ratio & rendering handled automatically by AVSampleBufferDisplayLayer
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }

    nonisolated func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        return false
    }
}
