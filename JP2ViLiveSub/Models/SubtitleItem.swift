import Foundation

struct SubtitleItem: Identifiable, Codable, Equatable {
    let id: UUID
    let startTime: TimeInterval
    let endTime: TimeInterval
    let createdAt: Date
    let japaneseText: String
    let romajiText: String
    let vietnameseText: String
    let isFinal: Bool
    let engineName: String

    init(
        id: UUID = UUID(),
        startTime: TimeInterval,
        endTime: TimeInterval,
        createdAt: Date = Date(),
        japaneseText: String,
        romajiText: String = "",
        vietnameseText: String,
        isFinal: Bool = true,
        engineName: String
    ) {
        self.id = id
        self.startTime = max(0, startTime)
        self.endTime = max(startTime, endTime)
        self.createdAt = createdAt
        self.japaneseText = japaneseText
        self.romajiText = romajiText
        self.vietnameseText = vietnameseText
        self.isFinal = isFinal
        self.engineName = engineName
    }
}

enum SubtitleExporter {
    /// Formats elapsed seconds into strict SubRip timestamp `HH:MM:SS,mmm`.
    static func formatSRTTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let totalMillis = Int((clamped * 1000.0).rounded())
        let millis = totalMillis % 1000
        let totalSeconds = totalMillis / 1000
        let secs = totalSeconds % 60
        let totalMinutes = totalSeconds / 60
        let mins = totalMinutes % 60
        let hours = totalMinutes / 60
        return String(format: "%02d:%02d:%02d,%03d", hours, mins, secs, millis)
    }

    static func exportSRT(items: [SubtitleItem], includeJapanese: Bool) -> String {
        guard !items.isEmpty else { return "" }
        var blocks: [String] = []
        blocks.reserveCapacity(items.count)

        for (idx, item) in items.enumerated() {
            let start = formatSRTTimestamp(item.startTime)
            let safeEnd = max(item.endTime, item.startTime + 0.8)
            let end = formatSRTTimestamp(safeEnd)
            var lines: [String] = [
                "\(idx + 1)",
                "\(start) --> \(end)",
                item.vietnameseText
            ]
            if includeJapanese && !item.japaneseText.isEmpty {
                lines.append(item.japaneseText)
            }
            blocks.append(lines.joined(separator: "\n"))
        }

        return blocks.joined(separator: "\n\n") + "\n"
    }

    static func exportTXT(
        items: [SubtitleItem],
        includeJapanese: Bool,
        includeRomaji: Bool
    ) -> String {
        guard !items.isEmpty else { return "" }
        return items.map { item in
            let ts = formatSRTTimestamp(item.startTime).replacingOccurrences(of: ",", with: ".")
            var parts: [String] = ["[\(ts)] \(item.vietnameseText)"]
            if includeJapanese && !item.japaneseText.isEmpty {
                parts.append("JP: \(item.japaneseText)")
            }
            if includeRomaji && !item.romajiText.isEmpty {
                parts.append("Romaji: \(item.romajiText)")
            }
            return parts.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }

    static func exportJSON(items: [SubtitleItem]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(items)
    }
}
