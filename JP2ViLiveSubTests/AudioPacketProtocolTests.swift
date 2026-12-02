import XCTest
@testable import JP2ViLiveSub

final class AudioPacketProtocolTests: XCTestCase {
    func testHeaderEncodeDecodeRoundTrip() {
        let header = AudioPacketHeader(
            packetType: .pcmMonoInt16,
            flags: [.micAudio],
            payloadLength: 2048,
            sampleRate: 48_000,
            channels: 1
        )
        let encoded = header.encode()
        XCTAssertEqual(encoded.count, AudioPacketHeader.byteSize)

        let decoded = AudioPacketHeader.decode(from: encoded)
        XCTAssertEqual(decoded, header)
    }

    func testStreamDecoderHandlesFragmentationAndGarbageResync() {
        let decoder = StreamPacketDecoder()
        let payload1 = Data([0x01, 0x02, 0x03, 0x04])
        let payload2 = Data([0x10, 0x20, 0x30, 0x40, 0x50, 0x60])

        let packet1 = AudioPacketFraming.encodePacket(
            type: .pcmMonoInt16,
            flags: [],
            sampleRate: 44_100,
            payload: payload1
        )
        let packet2 = AudioPacketFraming.encodePacket(
            type: .heartbeat,
            flags: [],
            sampleRate: 44_100,
            payload: payload2
        )

        var combined = Data([0xFF, 0xAA, 0x56]) // Corrupt noise + stray 0x56 byte
        combined.append(packet1)
        combined.append(packet2)

        var decodedAll: [DecodedAudioPacket] = []
        // Feed 3 bytes at a time to simulate arbitrary socket fragmentation
        var idx = 0
        while idx < combined.count {
            let end = min(combined.count, idx + 3)
            let slice = Data(combined[idx..<end])
            decodedAll.append(contentsOf: decoder.append(slice))
            idx = end
        }

        XCTAssertEqual(decodedAll.count, 2)
        XCTAssertEqual(decodedAll[0].header.packetType, .pcmMonoInt16)
        XCTAssertEqual(decodedAll[0].payload, payload1)
        XCTAssertEqual(decodedAll[1].header.packetType, .heartbeat)
        XCTAssertEqual(decodedAll[1].payload, payload2)
    }

    func testOversizedPayloadRejected() {
        let badHeader = AudioPacketHeader(
            packetType: .pcmMonoInt16,
            flags: [],
            payloadLength: AudioPacketHeader.maxPayloadBytes + 100,
            sampleRate: 44_100
        )
        XCTAssertNil(AudioPacketHeader.decode(from: badHeader.encode()))
    }

    func testBigEndianStereoInt16DownmixToLittleEndianMono() {
        // Frame 0: L = +1000 (0x03E8), R = +3000 (0x0BB8) => avg = +2000 (0x07D0 LE: D0 07)
        // Frame 1: L = -1000 (0xFC18), R = -3000 (0xF448) => avg = -2000 (0xF830 LE: 30 F8)
        let bigEndianBytes = Data([
            0x03, 0xE8, 0x0B, 0xB8,
            0xFC, 0x18, 0xF4, 0x48
        ])

        let (monoLE, rms) = PCMConverter.downmixInterleavedInt16ToMonoLE(
            data: bigEndianBytes,
            channels: 2,
            isBigEndian: true
        )

        XCTAssertEqual(monoLE, Data([0xD0, 0x07, 0x30, 0xF8]))
        XCTAssertGreaterThan(rms, 0.05)
        XCTAssertLessThan(rms, 0.08)
    }

    func testFloat32DownmixToMonoInt16LE() {
        // Stereo frame: L = 0.5, R = 0.5 => avg = 0.5 => ~16384
        let floats: [Float32] = [0.5, 0.5, -0.5, -0.5]
        let floatData = floats.withUnsafeBytes { Data($0) }

        let (monoLE, rms) = PCMConverter.downmixInterleavedFloat32ToMonoInt16LE(
            data: floatData,
            channels: 2,
            isBigEndian: false
        )

        XCTAssertEqual(monoLE.count, 4)
        let s0 = Int16(bitPattern: UInt16(monoLE[0]) | (UInt16(monoLE[1]) << 8))
        let s1 = Int16(bitPattern: UInt16(monoLE[2]) | (UInt16(monoLE[3]) << 8))
        XCTAssertEqual(s0, 16384)
        XCTAssertEqual(s1, -16384)
        XCTAssertEqual(rms, 0.5, accuracy: 0.01)
    }
}
