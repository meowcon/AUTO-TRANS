import XCTest
@testable import JP2ViLiveSub

final class TranslationParserTests: XCTestCase {
    func testParseGoogleGTXMultiSegmentResponse() throws {
        let jsonString = """
        [
          [
            ["Xin chào. ", "こんにちは。", null, null, 1],
            ["Hôm nay trời đẹp quá.", "今日はいい天気ですね。", null, null, 1]
          ],
          null,
          "ja"
        ]
        """
        let data = try XCTUnwrap(jsonString.data(using: .utf8))
        let parsed = FreeOnlineTranslator.parseGoogleGTXResponse(data)
        XCTAssertEqual(parsed, "Xin chào. Hôm nay trời đẹp quá.")
    }

    func testParseMyMemoryResponseAndEntityDecoding() throws {
        let jsonString = """
        {
          "responseData": {
            "translatedText": "Tôi thích &quot;anime&quot; Nhật Bản&#39;s."
          },
          "responseStatus": 200
        }
        """
        let data = try XCTUnwrap(jsonString.data(using: .utf8))
        let parsed = FreeOnlineTranslator.parseMyMemoryResponse(data)
        XCTAssertEqual(parsed, "Tôi thích \"anime\" Nhật Bản's.")
    }

    func testParseMyMemoryRejectsErrorStatus() throws {
        let jsonString = """
        {
          "responseData": {
            "translatedText": "MYMEMORY WARNING: QUOTA EXCEEDED"
          },
          "responseStatus": 429
        }
        """
        let data = try XCTUnwrap(jsonString.data(using: .utf8))
        XCTAssertNil(FreeOnlineTranslator.parseMyMemoryResponse(data))
    }

    func testTranslationLRUCacheEviction() {
        let cache = TranslationLRUCache(capacity: 2)
        cache.set(key: "a", value: "1")
        cache.set(key: "b", value: "2")
        // Touch "a" so "b" becomes least recently used
        XCTAssertEqual(cache.get(key: "a"), "1")

        cache.set(key: "c", value: "3")
        XCTAssertNil(cache.get(key: "b"))
        XCTAssertEqual(cache.get(key: "a"), "1")
        XCTAssertEqual(cache.get(key: "c"), "3")
    }

    func testOfflineJapaneseRomajiConverter() {
        let romaji = JapaneseRomajiConverter.toRomaji("ありがとう")
        XCTAssertFalse(romaji.isEmpty)
        XCTAssertTrue(romaji.lowercased().contains("arigatou"))
    }
}
