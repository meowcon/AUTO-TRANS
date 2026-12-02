import XCTest
@testable import JP2ViLiveSub

final class SubtitleExporterTests: XCTestCase {
    func testSRTTimestampFormattingEdgeCases() {
        XCTAssertEqual(SubtitleExporter.formatSRTTimestamp(0), "00:00:00,000")
        XCTAssertEqual(SubtitleExporter.formatSRTTimestamp(-5.0), "00:00:00,000")
        XCTAssertEqual(SubtitleExporter.formatSRTTimestamp(65.432), "00:01:05,432")
        XCTAssertEqual(SubtitleExporter.formatSRTTimestamp(3661.999), "01:01:01,999")
    }

    func testSRTExportBilingualVietnameseUTF8() {
        let items = [
            SubtitleItem(
                startTime: 1.5,
                endTime: 4.2,
                japaneseText: "おはようございます。",
                romajiText: "ohayou gozaimasu.",
                vietnameseText: "Chào buổi sáng.",
                engineName: "ONLINE"
            ),
            SubtitleItem(
                startTime: 5.0,
                endTime: 8.1,
                japaneseText: "日本語を勉強しています。",
                romajiText: "nihongo o benkyou shite imasu.",
                vietnameseText: "Tôi đang học tiếng Nhật.",
                engineName: "APPLE"
            )
        ]

        let srt = SubtitleExporter.exportSRT(items: items, includeJapanese: true)
        XCTAssertTrue(srt.contains("1\n00:00:01,500 --> 00:00:04,200\nChào buổi sáng.\nおはようございます。"))
        XCTAssertTrue(srt.contains("2\n00:00:05,000 --> 00:00:08,100\nTôi đang học tiếng Nhật.\n日本語を勉強しています。"))
    }

    func testJSONRoundTripPreservesUnicode() throws {
        let original = [
            SubtitleItem(
                startTime: 10.0,
                endTime: 12.5,
                japaneseText: "ありがとう！",
                romajiText: "arigatou!",
                vietnameseText: "Cảm ơn bạn rất nhiều!",
                engineName: "GEMINI"
            )
        ]

        let jsonData = try XCTUnwrap(SubtitleExporter.exportJSON(items: original))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([SubtitleItem].self, from: jsonData)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].vietnameseText, "Cảm ơn bạn rất nhiều!")
        XCTAssertEqual(decoded[0].japaneseText, "ありがとう！")
    }
}
