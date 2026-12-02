import Foundation
import AVFoundation
import MediaToolbox
import CoreMedia

private final class AudioTapContext {
    var processingFormat: AVAudioFormat?
    let queue = DispatchQueue(label: "com.jp2vi.livesub.localtap", qos: .userInitiated)
    let onBuffer: (AVAudioPCMBuffer, Float) -> Void

    init(onBuffer: @escaping (AVAudioPCMBuffer, Float) -> Void) {
        self.onBuffer = onBuffer
    }
}

/// Digital audio tap for local `AVPlayerItem` playback via `MTAudioProcessingTap`.
/// Extracts raw PCM audio silently without microphone bleed (works with headphones).
final class LocalVideoAudioTap {
    private static let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, tapStorageOut in
        tapStorageOut.pointee = clientInfo
    }

    private static let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
        let storage = MTAudioProcessingTapGetStorage(tap)
        Unmanaged<AudioTapContext>.fromOpaque(storage).release()
    }

    private static let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, processingFormat in
        let storage = MTAudioProcessingTapGetStorage(tap)
        let context = Unmanaged<AudioTapContext>.fromOpaque(storage).takeUnretainedValue()
        var asbd = processingFormat.pointee
        context.processingFormat = AVAudioFormat(streamDescription: &asbd)
    }

    private static let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

    private static let tapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
        var localFramesOut: CMItemCount = 0
        let status = MTAudioProcessingTapGetSourceAudio(
            tap,
            numberFrames,
            bufferListInOut,
            flagsOut,
            nil,
            &localFramesOut
        )
        numberFramesOut.pointee = localFramesOut
        guard status == noErr, localFramesOut > 0 else { return }

        let storage = MTAudioProcessingTapGetStorage(tap)
        let context = Unmanaged<AudioTapContext>.fromOpaque(storage).takeUnretainedValue()
        guard let format = context.processingFormat else { return }

        let frameCount = AVAudioFrameCount(localFramesOut)
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return
        }
        pcmBuffer.frameLength = frameCount

        let srcBuffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
        let dstBuffers = UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
        let copyCount = min(srcBuffers.count, dstBuffers.count)

        for i in 0..<copyCount {
            if let srcData = srcBuffers[i].mData, let dstData = dstBuffers[i].mData {
                let bytesToCopy = min(Int(srcBuffers[i].mDataByteSize), Int(dstBuffers[i].mDataByteSize))
                if bytesToCopy > 0 {
                    memcpy(dstData, srcData, bytesToCopy)
                    dstBuffers[i].mDataByteSize = UInt32(bytesToCopy)
                }
            }
        }

        let rms = PCMConverter.computeRMS(for: pcmBuffer)
        context.queue.async {
            context.onBuffer(pcmBuffer, rms)
        }
    }

    @discardableResult
    static func attach(
        to playerItem: AVPlayerItem,
        onBuffer: @escaping (AVAudioPCMBuffer, Float) -> Void
    ) async -> Bool {
        guard let audioTracks = try? await playerItem.asset.loadTracks(withMediaType: .audio),
              let firstTrack = audioTracks.first else {
            return false
        }

        let context = AudioTapContext(onBuffer: onBuffer)
        let retainedPtr = Unmanaged.passRetained(context).toOpaque()

        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: retainedPtr,
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: tapUnprepare,
            process: tapProcess
        )

        var tapUnmanaged: Unmanaged<MTAudioProcessingTap>?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PreEffects,
            &tapUnmanaged
        )

        guard status == noErr, let tap = tapUnmanaged?.takeRetainedValue() else {
            Unmanaged<AudioTapContext>.fromOpaque(retainedPtr).release()
            return false
        }

        let inputParams = AVMutableAudioMixInputParameters(track: firstTrack)
        inputParams.audioTapProcessor = tap

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = [inputParams]

        await MainActor.run {
            playerItem.audioMix = audioMix
        }
        return true
    }
}
