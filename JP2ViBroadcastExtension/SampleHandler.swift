import Foundation
import ReplayKit
import CoreMedia

final class SampleHandler: RPBroadcastSampleHandler {
    private let audioClient = BroadcastAudioClient()
    private var includeMicAudio: Bool = false
    private var lastPreferenceCheckTime: TimeInterval = 0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        guard AppGroupConfig.resolveContainerURL() != nil else {
            let candidates = AppGroupConfig.candidateGroupIdentifiers().joined(separator: ", ")
            let error = NSError(
                domain: "com.jp2vi.livesub.BroadcastExtension",
                code: 1001,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Không truy cập được App Group dùng chung (\(candidates)). Nếu bạn cài bằng tài khoản Apple miễn phí (Sideload), hãy dùng chế độ 'Micro / Loa ngoài' hoặc bản JP2ViLiveSub-Lite."
                ]
            )
            finishBroadcastWithError(error)
            return
        }

        refreshSharedPreferences(force: true)
        audioClient.start()
    }

    override func broadcastPaused() {
        audioClient.sendHeartbeat(paused: true)
    }

    override func broadcastResumed() {
        refreshSharedPreferences(force: true)
        audioClient.sendHeartbeat(paused: false)
    }

    override func broadcastFinished() {
        audioClient.stop()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        // Immediately discard video frames so extension memory stays well below ReplayKit's 50 MB Jetsam ceiling
        switch sampleBufferType {
        case .video:
            return
        case .audioApp:
            autoreleasepool {
                handleAudioSample(sampleBuffer, isMic: false)
            }
        case .audioMic:
            refreshSharedPreferences(force: false)
            guard includeMicAudio else { return }
            autoreleasepool {
                handleAudioSample(sampleBuffer, isMic: true)
            }
        @unknown default:
            return
        }
    }

    private func handleAudioSample(_ sampleBuffer: CMSampleBuffer, isMic: Bool) {
        guard let converted = PCMConverter.extractMonoInt16LE(from: sampleBuffer) else {
            return
        }
        audioClient.sendAudio(
            pcmData: converted.data,
            sampleRate: converted.sampleRate,
            isMic: isMic,
            rms: converted.rms
        )
    }

    private func refreshSharedPreferences(force: Bool) {
        let now = Date().timeIntervalSince1970
        guard force || (now - lastPreferenceCheckTime) >= 2.0 else { return }
        lastPreferenceCheckTime = now
        if let defaults = AppGroupConfig.sharedDefaults() {
            includeMicAudio = defaults.bool(forKey: AppGroupConfig.includeMicInBroadcastKey)
        }
    }
}
