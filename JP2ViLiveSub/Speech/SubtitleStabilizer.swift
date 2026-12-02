import Foundation

enum StabilizerAction: Equatable {
    case translatePartial(text: String, sequence: Int)
    case commitSegment(japanese: String, sequence: Int)
}

/// Deterministic Japanese live-transcription stabilizer & clause splitter.
/// Separates already-committed speech prefixes (tolerating ASR Kanji revisions),
/// splits completed Japanese clauses immediately for crisp subtitles, and throttles
/// partial translation updates so the translator isn't flooded.
final class SubtitleStabilizer {
    struct Configuration: Equatable {
        var maxLineCharacters: Int = 42
        var softSplitMinChars: Int = 16
        var minPartialDeltaChars: Int = 3
        var partialTranslateInterval: TimeInterval = 0.45
        var silenceFlushSeconds: TimeInterval = 0.85
    }

    var configuration: Configuration

    private var committedPrefix: String = ""
    private var activeClause: String = ""
    private var lastTranscriptUpdateAt: Date?
    private var lastPartialSentText: String = ""
    private var lastPartialSentAt: Date = .distantPast
    private var sequenceCounter: Int = 0

    private static let hardTerminators: Set<Character> = ["。", "！", "？", "…", "!", "?", "\n"]
    private static let politeEndings: [String] = [
        "ました", "でした", "ません", "ですね", "ですよ", "ですね", "けど", "けれど", "です", "ます"
    ]
    private static let particleCutPoints: Set<Character> = [
        "、", "は", "が", "を", "に", "で", "と", "の", "も", "へ"
    ]

    init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    func reset() {
        committedPrefix = ""
        activeClause = ""
        lastTranscriptUpdateAt = nil
        lastPartialSentText = ""
        lastPartialSentAt = .distantPast
    }

    func processTranscript(
        _ fullText: String,
        isFinal: Bool,
        now: Date = Date()
    ) -> [StabilizerAction] {
        let normalizedFull = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedFull.isEmpty else {
            return []
        }

        lastTranscriptUpdateAt = now
        var remainder = extractUncommittedRemainder(from: normalizedFull)
        var actions: [StabilizerAction] = []

        // Split completed clauses out of remainder
        while let splitResult = extractNextCompletedClause(from: remainder, isFinal: isFinal) {
            let clause = splitResult.clause.trimmingCharacters(in: .whitespacesAndNewlines)
            let consumedCount = splitResult.consumedCount
            if !clause.isEmpty {
                sequenceCounter += 1
                actions.append(.commitSegment(japanese: clause, sequence: sequenceCounter))
                lastPartialSentText = ""
            }

            let consumedText = String(remainder.prefix(consumedCount))
            committedPrefix += consumedText
            remainder = String(remainder.dropFirst(consumedCount))
                .trimmingLeadingWhitespace()
        }

        activeClause = remainder

        if isFinal {
            if !activeClause.isEmpty {
                let tail = activeClause
                committedPrefix += tail
                activeClause = ""
                sequenceCounter += 1
                actions.append(.commitSegment(japanese: tail, sequence: sequenceCounter))
                lastPartialSentText = ""
            }
            return actions
        }

        if !activeClause.isEmpty && shouldEmitPartial(for: activeClause, now: now) {
            sequenceCounter += 1
            lastPartialSentText = activeClause
            lastPartialSentAt = now
            actions.append(.translatePartial(text: activeClause, sequence: sequenceCounter))
        }

        return actions
    }

    func checkSilenceFlush(now: Date = Date()) -> StabilizerAction? {
        guard !activeClause.isEmpty,
              let lastUpdate = lastTranscriptUpdateAt else {
            return nil
        }

        guard now.timeIntervalSince(lastUpdate) >= configuration.silenceFlushSeconds else {
            return nil
        }

        let committed = activeClause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !committed.isEmpty else { return nil }

        committedPrefix += activeClause
        activeClause = ""
        lastPartialSentText = ""
        lastTranscriptUpdateAt = nil
        sequenceCounter += 1
        return .commitSegment(japanese: committed, sequence: sequenceCounter)
    }

    func onRecognizerSessionRotated() -> StabilizerAction? {
        let leftover = activeClause.trimmingCharacters(in: .whitespacesAndNewlines)
        committedPrefix = ""
        activeClause = ""
        lastPartialSentText = ""
        lastTranscriptUpdateAt = nil

        guard !leftover.isEmpty else { return nil }
        sequenceCounter += 1
        return .commitSegment(japanese: leftover, sequence: sequenceCounter)
    }

    var currentActiveClause: String {
        activeClause
    }

    // MARK: - Helpers

    private func extractUncommittedRemainder(from fullText: String) -> String {
        guard !committedPrefix.isEmpty else { return fullText }

        if fullText.hasPrefix(committedPrefix) {
            return String(fullText.dropFirst(committedPrefix.count))
                .trimmingLeadingWhitespace()
        }

        // Handle ASR Kanji/punctuation revision within committedPrefix by anchoring on tail substring
        let tailLen = min(6, committedPrefix.count)
        if tailLen >= 2 {
            let anchor = String(committedPrefix.suffix(tailLen))
            if let anchorRange = fullText.range(of: anchor) {
                let afterAnchor = String(fullText[anchorRange.upperBound...])
                    .trimmingLeadingWhitespace()
                // Re-align committedPrefix to what fullText currently has up to anchor
                committedPrefix = String(fullText[..<anchorRange.upperBound])
                return afterAnchor
            }
        }

        // Longest common prefix fallback
        let prefixCount = zip(committedPrefix, fullText).prefix { $0 == $1 }.count
        if prefixCount >= max(2, committedPrefix.count / 2) {
            committedPrefix = String(fullText.prefix(prefixCount))
            return String(fullText.dropFirst(prefixCount))
                .trimmingLeadingWhitespace()
        }

        // Recognizer appears to have started a brand new utterance
        if fullText.count < committedPrefix.count / 2 {
            committedPrefix = ""
            return fullText
        }

        let safeDrop = min(committedPrefix.count, fullText.count)
        return String(fullText.dropFirst(safeDrop))
            .trimmingLeadingWhitespace()
    }

    private func extractNextCompletedClause(
        from text: String,
        isFinal: Bool
    ) -> (clause: String, consumedCount: Int)? {
        guard !text.isEmpty else { return nil }

        // 1. Hard sentence punctuation (。！？…\n)
        for (offset, ch) in text.enumerated() {
            if Self.hardTerminators.contains(ch) {
                let count = offset + 1
                let slice = String(text.prefix(count))
                return (slice, count)
            }
        }

        // 2. Soft break on comma when long enough and followed by remaining text
        if text.count >= configuration.softSplitMinChars + 4 {
            for (offset, ch) in text.enumerated() where ch == "、" {
                let count = offset + 1
                if count >= configuration.softSplitMinChars && count < text.count {
                    return (String(text.prefix(count)), count)
                }
            }
        }

        // 3. Soft break on Japanese polite predicate endings when followed by more speech
        if text.count >= configuration.softSplitMinChars + 3 {
            for ending in Self.politeEndings {
                if let range = text.range(of: ending) {
                    let distance = text.distance(from: text.startIndex, to: range.upperBound)
                    if distance >= configuration.softSplitMinChars && distance < text.count {
                        return (String(text[..<range.upperBound]), distance)
                    }
                }
            }
        }

        // 4. Hard wrap if exceeding maxLineCharacters
        if !isFinal && text.count >= configuration.maxLineCharacters {
            let limitIndex = text.index(text.startIndex, offsetBy: configuration.maxLineCharacters)
            let window = text[..<limitIndex]
            let minCut = min(18, configuration.maxLineCharacters / 2)

            if let cutOffset = findBestParticleCutOffset(in: window, minOffset: minCut) {
                return (String(text.prefix(cutOffset)), cutOffset)
            }

            return (String(window), configuration.maxLineCharacters)
        }

        return nil
    }

    private func findBestParticleCutOffset(in window: Substring, minOffset: Int) -> Int? {
        var best: Int?
        for (offset, ch) in window.enumerated() {
            let cutPos = offset + 1
            if cutPos >= minOffset && Self.particleCutPoints.contains(ch) {
                best = cutPos
            }
        }
        return best
    }

    private func shouldEmitPartial(for text: String, now: Date) -> Bool {
        if lastPartialSentText.isEmpty {
            return text.count >= 2
        }

        let charDelta = abs(text.count - lastPartialSentText.count)
        let elapsed = now.timeIntervalSince(lastPartialSentAt)
        return (charDelta >= configuration.minPartialDeltaChars && elapsed >= 0.20)
            || (text != lastPartialSentText && elapsed >= configuration.partialTranslateInterval)
    }
}

private extension String {
    func trimmingLeadingWhitespace() -> String {
        guard let firstNonSpace = firstIndex(where: { !$0.isWhitespace && !$0.isNewline }) else {
            return ""
        }
        return String(self[firstNonSpace...])
    }
}
