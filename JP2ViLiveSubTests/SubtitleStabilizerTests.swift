import XCTest
@testable import JP2ViLiveSub

final class SubtitleStabilizerTests: XCTestCase {
    func testHardPunctuationSplitsImmediately() {
        let stabilizer = SubtitleStabilizer()
        let t0 = Date(timeIntervalSince1970: 1000)

        let actions = stabilizer.processTranscript(
            "おはようございます。今日も頑張りましょう",
            isFinal: false,
            now: t0
        )

        XCTAssertEqual(actions.count, 2)
        if case .commitSegment(let jp, _) = actions[0] {
            XCTAssertEqual(jp, "おはようございます。")
        } else {
            XCTFail("Expected committed segment first")
        }

        if case .translatePartial(let partial, _) = actions[1] {
            XCTAssertEqual(partial, "今日も頑張りましょう")
        } else {
            XCTFail("Expected partial segment second")
        }
    }

    func testCommittedPrefixHandlesMinorKanjiRevision() {
        let stabilizer = SubtitleStabilizer()
        let t0 = Date(timeIntervalSince1970: 1000)

        _ = stabilizer.processTranscript("今日はいい天気です。", isFinal: false, now: t0)
        // Simulate ASR revising Hiragana -> Kanji inside already committed sentence
        let actions = stabilizer.processTranscript(
            "きょうはいい天気です。明日も晴れます！",
            isFinal: false,
            now: t0.addingTimeInterval(0.6)
        )

        XCTAssertEqual(actions.count, 1)
        if case .commitSegment(let jp, _) = actions[0] {
            XCTAssertEqual(jp, "明日も晴れます！")
        } else {
            XCTFail("Expected only the newly completed second sentence")
        }
    }

    func testSilenceFlushCommitsActiveClause() {
        var config = SubtitleStabilizer.Configuration()
        config.silenceFlushSeconds = 0.8
        let stabilizer = SubtitleStabilizer(configuration: config)
        let t0 = Date(timeIntervalSince1970: 2000)

        _ = stabilizer.processTranscript("これはテストです", isFinal: false, now: t0)

        XCTAssertNil(stabilizer.checkSilenceFlush(now: t0.addingTimeInterval(0.4)))
        let flushed = stabilizer.checkSilenceFlush(now: t0.addingTimeInterval(0.9))
        if case .commitSegment(let jp, _) = flushed {
            XCTAssertEqual(jp, "これはテストです")
        } else {
            XCTFail("Expected silence flush to commit active clause")
        }
        XCTAssertTrue(stabilizer.currentActiveClause.isEmpty)
    }

    func testMaxLineCharactersWrapsLongSpeechWithoutPunctuation() {
        var config = SubtitleStabilizer.Configuration()
        config.maxLineCharacters = 24
        config.softSplitMinChars = 100 // Force wrap branch
        let stabilizer = SubtitleStabilizer(configuration: config)
        let longText = "わたしはきのうとうきょうでともだちとあいました"

        let actions = stabilizer.processTranscript(longText, isFinal: false, now: Date())
        let commits = actions.compactMap { action -> String? in
            if case .commitSegment(let jp, _) = action { return jp }
            return nil
        }

        XCTAssertFalse(commits.isEmpty)
        XCTAssertLessThanOrEqual(commits[0].count, 24)
    }

    func testSessionRotationFlushesAndResetsPrefix() {
        let stabilizer = SubtitleStabilizer()
        let t0 = Date(timeIntervalSince1970: 3000)

        _ = stabilizer.processTranscript("最初の文。次の途中", isFinal: false, now: t0)
        let rotated = stabilizer.onRecognizerSessionRotated()

        if case .commitSegment(let jp, _) = rotated {
            XCTAssertEqual(jp, "次の途中")
        } else {
            XCTFail("Expected leftover active clause on rotation")
        }

        let afterRotation = stabilizer.processTranscript("新しいセッション。", isFinal: false, now: t0.addingTimeInterval(1))
        if case .commitSegment(let jp, _) = afterRotation.first {
            XCTAssertEqual(jp, "新しいセッション。")
        } else {
            XCTFail("Expected clean prefix state after rotation")
        }
    }
}
