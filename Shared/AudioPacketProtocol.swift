import Foundation
import CoreMedia
import AudioToolbox
import AVFoundation

public enum AudioPacketType: UInt8, Equatable {
    case pcmMonoInt16 = 1
    case heartbeat = 2
    case broadcastStopped = 3
}

public struct AudioPacketFlags: OptionSet {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let micAudio = AudioPacketFlags(rawValue: 1 << 0)
}

/// Fixed 14-byte little-endian binary header for IPC audio streaming:
/// - [0..<2]  magic: UInt16 = 0x4A56 ("JV")
/// - [2]      packetType: UInt8
/// - [3]      flags: UInt8
/// - [4..<8]  payloadLength: UInt32
/// - [8..<12] sampleRate: UInt32
/// - [12..<14] channels: UInt16
public struct AudioPacketHeader: Equatable {
    public static let magicValue: UInt16 = 0x4A56
    public static let byteSize: Int = 14
    public static let maxPayloadBytes: UInt32 = 262_144

    public let packetType: AudioPacketType
    public let flags: AudioPacketFlags
    public let payloadLength: UInt32
    public let sampleRate: UInt32
    public let channels: UInt16

    public init(
        packetType: AudioPacketType,
        flags: AudioPacketFlags = [],
        payloadLength: UInt32,
        sampleRate: UInt32,
        channels: UInt16 = 1
    ) {
        self.packetType = packetType
        self.flags = flags
        self.payloadLength = payloadLength
        self.sampleRate = sampleRate
        self.channels = channels
    }

    public func encode() -> Data {
        var data = Data(capacity: Self.byteSize)
        data.appendLittleEndian(Self.magicValue)
        data.append(packetType.rawValue)
        data.append(flags.rawValue)
        data.appendLittleEndian(payloadLength)
        data.appendLittleEndian(sampleRate)
        data.appendLittleEndian(channels)
        return data
    }

    public static func decode(from data: Data) -> AudioPacketHeader? {
        guard data.count >= byteSize else { return nil }
        let base = data.startIndex
        let magic = data.readUInt16LE(at: base)
        guard magic == magicValue else { return nil }

        guard let type = AudioPacketType(rawValue: data[base + 2]) else { return nil }
        let flags = AudioPacketFlags(rawValue: data[base + 3])
        let payloadLength = data.readUInt32LE(at: base + 4)
        let sampleRate = data.readUInt32LE(at: base + 8)
        let channels = data.readUInt16LE(at: base + 12)

        guard payloadLength <= maxPayloadBytes else { return nil }

        return AudioPacketHeader(
            packetType: type,
            flags: flags,
            payloadLength: payloadLength,
            sampleRate: sampleRate,
            channels: channels
        )
    }
}

public struct DecodedAudioPacket: Equatable {
    public let header: AudioPacketHeader
    public let payload: Data
}

public enum AudioPacketFraming {
    public static func encodePacket(
        type: AudioPacketType,
        flags: AudioPacketFlags = [],
        sampleRate: UInt32,
        channels: UInt16 = 1,
        payload: Data
    ) -> Data {
        let header = AudioPacketHeader(
            packetType: type,
            flags: flags,
            payloadLength: UInt32(payload.count),
            sampleRate: sampleRate,
            channels: channels
        )
        var out = Data(capacity: AudioPacketHeader.byteSize + payload.count)
        out.append(header.encode())
        out.append(payload)
        return out
    }
}

/// Stateful stream parser that safely handles arbitrary TCP/UNIX stream fragmentation
/// and automatically resynchronizes if corrupt bytes appear.
public final class StreamPacketDecoder {
    private var buffer = Data()

    public init() {}

    public func reset() {
        buffer.removeAll(keepingCapacity: false)
    }

    public func append(_ chunk: Data) -> [DecodedAudioPacket] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(chunk)

        var packets: [DecodedAudioPacket] = []

        while buffer.count >= AudioPacketHeader.byteSize {
            let magic = buffer.readUInt16LE(at: buffer.startIndex)
            if magic != AudioPacketHeader.magicValue {
                // Scan ahead to find next valid magic header
                if let resyncOffset = findNextMagicOffset(in: buffer) {
                    buffer.removeFirst(resyncOffset)
                    continue
                } else {
                    // Retain last byte in case 0x56 splits across chunks (0x56, 0x4A in LE)
                    let keepTail = buffer.last == 0x56 ? 1 : 0
                    let dropCount = buffer.count - keepTail
                    if dropCount > 0 {
                        buffer.removeFirst(dropCount)
                    }
                    break
                }
            }

            guard let header = AudioPacketHeader.decode(from: buffer) else {
                // Corrupt header fields (bad type or oversized payload): skip 2 magic bytes and resync
                buffer.removeFirst(2)
                continue
            }

            let totalNeeded = AudioPacketHeader.byteSize + Int(header.payloadLength)
            guard buffer.count >= totalNeeded else {
                break
            }

            let payloadStart = buffer.index(buffer.startIndex, offsetBy: AudioPacketHeader.byteSize)
            let payloadEnd = buffer.index(payloadStart, offsetBy: Int(header.payloadLength))
            let payload = Data(buffer[payloadStart..<payloadEnd])
            packets.append(DecodedAudioPacket(header: header, payload: payload))
            buffer.removeFirst(totalNeeded)
        }

        // Safety cap against unbounded buffering if garbage persists
        if buffer.count > Int(AudioPacketHeader.maxPayloadBytes) * 2 {
            buffer.removeAll(keepingCapacity: false)
        }

        return packets
    }

    private func findNextMagicOffset(in data: Data) -> Int? {
        let count = data.count
        guard count >= 2 else { return nil }
        for offset in 1..<(count - 1) {
            let idx = data.index(data.startIndex, offsetBy: offset)
            if data.readUInt16LE(at: idx) == AudioPacketHeader.magicValue {
                return offset
            }
        }
        return nil
    }
}

public enum PCMConverter {
    public struct ConvertedAudio {
        public let data: Data
        public let sampleRate: UInt32
        public let rms: Float
    }

    /// Extracts audio from a ReplayKit `CMSampleBuffer` (handling Int16/Float32, interleaved/non-interleaved,
    /// and big-endian/little-endian layouts) and converts it into Mono Int16 Little-Endian PCM.
    public static func extractMonoInt16LE(from sampleBuffer: CMSampleBuffer) -> ConvertedAudio? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }

        let asbd = asbdPtr.pointee
        guard asbd.mFormatID == kAudioFormatLinearPCM else { return nil }

        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numSamples > 0 else { return nil }

        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let flags = asbd.mFormatFlags
        let isFloat = (flags & kAudioFormatFlagIsFloat) != 0
        let isBigEndian = (flags & kAudioFormatFlagIsBigEndian) != 0
        let isNonInterleaved = (flags & kAudioFormatFlagIsNonInterleaved) != 0
        let bitsPerChannel = Int(asbd.mBitsPerChannel)
        let sampleRate = UInt32(max(8000, Int(asbd.mSampleRate.rounded())))

        var sizeNeeded: Int = 0
        let sizeQueryStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &sizeNeeded,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard sizeQueryStatus == noErr || sizeNeeded > 0 else { return nil }

        let allocSize = max(sizeNeeded, MemoryLayout<AudioBufferList>.size)
        let rawListPtr = UnsafeMutableRawPointer.allocate(
            byteCount: allocSize,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawListPtr.deallocate() }

        let ablPtr = rawListPtr.assumingMemoryBound(to: AudioBufferList.self)
        var blockBuffer: CMBlockBuffer?

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: allocSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return nil }

        let audioBuffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        guard !audioBuffers.isEmpty else { return nil }

        if !isFloat && bitsPerChannel == 16 {
            if isNonInterleaved {
                var channelDataList: [Data] = []
                channelDataList.reserveCapacity(audioBuffers.count)
                for buf in audioBuffers {
                    guard let ptr = buf.mData, buf.mDataByteSize > 0 else { continue }
                    channelDataList.append(Data(bytes: ptr, count: Int(buf.mDataByteSize)))
                }
                guard !channelDataList.isEmpty else { return nil }
                let (mono, rms) = downmixNonInterleavedInt16ToMonoLE(
                    channelDatas: channelDataList,
                    isBigEndian: isBigEndian
                )
                return ConvertedAudio(data: mono, sampleRate: sampleRate, rms: rms)
            } else {
                guard let ptr = audioBuffers[0].mData, audioBuffers[0].mDataByteSize > 0 else { return nil }
                let rawData = Data(bytes: ptr, count: Int(audioBuffers[0].mDataByteSize))
                let (mono, rms) = downmixInterleavedInt16ToMonoLE(
                    data: rawData,
                    channels: channels,
                    isBigEndian: isBigEndian
                )
                return ConvertedAudio(data: mono, sampleRate: sampleRate, rms: rms)
            }
        } else if isFloat && bitsPerChannel == 32 {
            if isNonInterleaved {
                var channelDataList: [Data] = []
                channelDataList.reserveCapacity(audioBuffers.count)
                for buf in audioBuffers {
                    guard let ptr = buf.mData, buf.mDataByteSize > 0 else { continue }
                    channelDataList.append(Data(bytes: ptr, count: Int(buf.mDataByteSize)))
                }
                guard !channelDataList.isEmpty else { return nil }
                let (mono, rms) = downmixNonInterleavedFloat32ToMonoInt16LE(
                    channelDatas: channelDataList,
                    isBigEndian: isBigEndian
                )
                return ConvertedAudio(data: mono, sampleRate: sampleRate, rms: rms)
            } else {
                guard let ptr = audioBuffers[0].mData, audioBuffers[0].mDataByteSize > 0 else { return nil }
                let rawData = Data(bytes: ptr, count: Int(audioBuffers[0].mDataByteSize))
                let (mono, rms) = downmixInterleavedFloat32ToMonoInt16LE(
                    data: rawData,
                    channels: channels,
                    isBigEndian: isBigEndian
                )
                return ConvertedAudio(data: mono, sampleRate: sampleRate, rms: rms)
            }
        }

        return nil
    }

    public static func downmixInterleavedInt16ToMonoLE(
        data: Data,
        channels: Int,
        isBigEndian: Bool
    ) -> (data: Data, rms: Float) {
        let ch = max(1, channels)
        let totalSamples = data.count / 2
        let frameCount = totalSamples / ch
        guard frameCount > 0 else { return (Data(), 0) }

        var out = Data(count: frameCount * 2)
        var sumSquares: Double = 0

        data.withUnsafeBytes { (rawIn: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (rawOut: UnsafeMutableRawBufferPointer) in
                for frame in 0..<frameCount {
                    var acc: Int32 = 0
                    let base = frame * ch
                    for c in 0..<ch {
                        let byteIdx = (base + c) * 2
                        let b0 = UInt16(rawIn[byteIdx])
                        let b1 = UInt16(rawIn[byteIdx + 1])
                        let hostWord = isBigEndian ? ((b0 << 8) | b1) : (b0 | (b1 << 8))
                        acc += Int32(Int16(bitPattern: hostWord))
                    }
                    let averaged = Int16(clamping: acc / Int32(ch))
                    let norm = Double(averaged) / 32768.0
                    sumSquares += norm * norm
                    let u16 = UInt16(bitPattern: averaged)
                    rawOut[frame * 2] = UInt8(truncatingIfNeeded: u16)
                    rawOut[frame * 2 + 1] = UInt8(truncatingIfNeeded: u16 >> 8)
                }
            }
        }

        let rms = Float(sqrt(sumSquares / Double(frameCount)))
        return (out, min(1.0, rms))
    }

    public static func downmixNonInterleavedInt16ToMonoLE(
        channelDatas: [Data],
        isBigEndian: Bool
    ) -> (data: Data, rms: Float) {
        guard !channelDatas.isEmpty else { return (Data(), 0) }
        let frameCount = channelDatas.map { $0.count / 2 }.min() ?? 0
        guard frameCount > 0 else { return (Data(), 0) }

        let chCount = Int32(channelDatas.count)
        var accum = [Int32](repeating: 0, count: frameCount)

        for chData in channelDatas {
            chData.withUnsafeBytes { (rawIn: UnsafeRawBufferPointer) in
                for frame in 0..<frameCount {
                    let byteIdx = frame * 2
                    let b0 = UInt16(rawIn[byteIdx])
                    let b1 = UInt16(rawIn[byteIdx + 1])
                    let hostWord = isBigEndian ? ((b0 << 8) | b1) : (b0 | (b1 << 8))
                    accum[frame] += Int32(Int16(bitPattern: hostWord))
                }
            }
        }

        var out = Data(count: frameCount * 2)
        var sumSquares: Double = 0
        out.withUnsafeMutableBytes { (rawOut: UnsafeMutableRawBufferPointer) in
            for frame in 0..<frameCount {
                let averaged = Int16(clamping: accum[frame] / chCount)
                let norm = Double(averaged) / 32768.0
                sumSquares += norm * norm
                let u16 = UInt16(bitPattern: averaged)
                rawOut[frame * 2] = UInt8(truncatingIfNeeded: u16)
                rawOut[frame * 2 + 1] = UInt8(truncatingIfNeeded: u16 >> 8)
            }
        }

        let rms = Float(sqrt(sumSquares / Double(frameCount)))
        return (out, min(1.0, rms))
    }

    public static func downmixInterleavedFloat32ToMonoInt16LE(
        data: Data,
        channels: Int,
        isBigEndian: Bool
    ) -> (data: Data, rms: Float) {
        let ch = max(1, channels)
        let totalFloats = data.count / 4
        let frameCount = totalFloats / ch
        guard frameCount > 0 else { return (Data(), 0) }

        var out = Data(count: frameCount * 2)
        var sumSquares: Double = 0

        data.withUnsafeBytes { (rawIn: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (rawOut: UnsafeMutableRawBufferPointer) in
                for frame in 0..<frameCount {
                    var acc: Float = 0
                    let base = frame * ch
                    for c in 0..<ch {
                        let byteIdx = (base + c) * 4
                        let b0 = UInt32(rawIn[byteIdx])
                        let b1 = UInt32(rawIn[byteIdx + 1])
                        let b2 = UInt32(rawIn[byteIdx + 2])
                        let b3 = UInt32(rawIn[byteIdx + 3])
                        let bits = isBigEndian
                            ? ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
                            : (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
                        let sample = Float(bitPattern: bits)
                        acc += sample.isFinite ? sample : 0
                    }
                    let avg = max(-1.0, min(1.0, acc / Float(ch)))
                    sumSquares += Double(avg) * Double(avg)
                    let scaled = Int16(clamping: Int((avg * 32767.0).rounded()))
                    let u16 = UInt16(bitPattern: scaled)
                    rawOut[frame * 2] = UInt8(truncatingIfNeeded: u16)
                    rawOut[frame * 2 + 1] = UInt8(truncatingIfNeeded: u16 >> 8)
                }
            }
        }

        let rms = Float(sqrt(sumSquares / Double(frameCount)))
        return (out, min(1.0, rms))
    }

    public static func downmixNonInterleavedFloat32ToMonoInt16LE(
        channelDatas: [Data],
        isBigEndian: Bool
    ) -> (data: Data, rms: Float) {
        guard !channelDatas.isEmpty else { return (Data(), 0) }
        let frameCount = channelDatas.map { $0.count / 4 }.min() ?? 0
        guard frameCount > 0 else { return (Data(), 0) }

        let chCount = Float(channelDatas.count)
        var accum = [Float](repeating: 0, count: frameCount)

        for chData in channelDatas {
            chData.withUnsafeBytes { (rawIn: UnsafeRawBufferPointer) in
                for frame in 0..<frameCount {
                    let byteIdx = frame * 4
                    let b0 = UInt32(rawIn[byteIdx])
                    let b1 = UInt32(rawIn[byteIdx + 1])
                    let b2 = UInt32(rawIn[byteIdx + 2])
                    let b3 = UInt32(rawIn[byteIdx + 3])
                    let bits = isBigEndian
                        ? ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
                        : (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
                    let sample = Float(bitPattern: bits)
                    accum[frame] += sample.isFinite ? sample : 0
                }
            }
        }

        var out = Data(count: frameCount * 2)
        var sumSquares: Double = 0
        out.withUnsafeMutableBytes { (rawOut: UnsafeMutableRawBufferPointer) in
            for frame in 0..<frameCount {
                let avg = max(-1.0, min(1.0, accum[frame] / chCount))
                sumSquares += Double(avg) * Double(avg)
                let scaled = Int16(clamping: Int((avg * 32767.0).rounded()))
                let u16 = UInt16(bitPattern: scaled)
                rawOut[frame * 2] = UInt8(truncatingIfNeeded: u16)
                rawOut[frame * 2 + 1] = UInt8(truncatingIfNeeded: u16 >> 8)
            }
        }

        let rms = Float(sqrt(sumSquares / Double(frameCount)))
        return (out, min(1.0, rms))
    }

    public static func computeRMS(for pcmBuffer: AVAudioPCMBuffer) -> Float {
        let frameCount = Int(pcmBuffer.frameLength)
        guard frameCount > 0 else { return 0 }

        if let floatData = pcmBuffer.floatChannelData {
            let ptr = floatData[0]
            var sum: Double = 0
            for i in 0..<frameCount {
                let v = Double(ptr[i])
                sum += v * v
            }
            return min(1.0, Float(sqrt(sum / Double(frameCount))))
        }

        if let int16Data = pcmBuffer.int16ChannelData {
            let ptr = int16Data[0]
            let channels = max(1, Int(pcmBuffer.format.channelCount))
            let stride = pcmBuffer.format.isInterleaved ? channels : 1
            var sum: Double = 0
            for i in 0..<frameCount {
                let v = Double(ptr[i * stride]) / 32768.0
                sum += v * v
            }
            return min(1.0, Float(sqrt(sum / Double(frameCount))))
        }

        return 0
    }
}

private extension Data {
    mutating func appendLittleEndian(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendLittleEndian(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    func readUInt16LE(at index: Index) -> UInt16 {
        let b0 = UInt16(self[index])
        let b1 = UInt16(self[self.index(after: index)])
        return b0 | (b1 << 8)
    }

    func readUInt32LE(at index: Index) -> UInt32 {
        let i1 = self.index(after: index)
        let i2 = self.index(after: i1)
        let i3 = self.index(after: i2)
        return UInt32(self[index])
            | (UInt32(self[i1]) << 8)
            | (UInt32(self[i2]) << 16)
            | (UInt32(self[i3]) << 24)
    }
}
