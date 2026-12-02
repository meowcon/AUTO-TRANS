import Foundation

/// Thread-safe bounded LRU translation cache (normalizes Japanese punctuation/whitespace).
final class TranslationLRUCache {
    private let lock = NSLock()
    private let capacity: Int
    private var entries: [String: String] = [:]
    private var order: [String] = []

    init(capacity: Int = 500) {
        self.capacity = max(1, capacity)
    }

    static func normalizedKey(for japanese: String, engineKey: String) -> String {
        let trimmed = japanese.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(engineKey)::\(trimmed)"
    }

    func get(key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let value = entries[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return value
    }

    func set(key: String, value: String) {
        lock.lock()
        defer { lock.unlock() }
        if entries[key] != nil {
            entries[key] = value
            if let idx = order.firstIndex(of: key) {
                order.remove(at: idx)
                order.append(key)
            }
            return
        }

        if order.count >= capacity, let oldest = order.first {
            order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
        entries[key] = value
        order.append(key)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        order.removeAll()
    }
}

struct TranslationOutput: Equatable {
    let vietnamese: String
    let engineBadge: String
}

/// Orchestrates translation across Apple On-Device (iOS 18+ foreground),
/// Free Online (GTX + MyMemory), Gemini, OpenAI-compatible LLMs, and DeepL,
/// with LRU caching and sliding dialogue context.
@MainActor
final class TranslationRouter {
    private let freeTranslator = FreeOnlineTranslator()
    private let aiTranslator = CustomAITranslator()
    private let cache = TranslationLRUCache(capacity: 500)
    private var contextHistory: [DialogueContextPair] = []

    func clearContextAndCache() {
        contextHistory.removeAll()
        cache.clear()
    }

    func recordCommittedDialogue(japanese: String, vietnamese: String) {
        let cleanJP = japanese.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVI = vietnamese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanJP.isEmpty, !cleanVI.isEmpty else { return }
        contextHistory.append(DialogueContextPair(japanese: cleanJP, vietnamese: cleanVI))
        if contextHistory.count > 6 {
            contextHistory.removeFirst(contextHistory.count - 6)
        }
    }

    func translate(
        japanese: String,
        settings: AppSettings,
        appleBridge: AppleTranslationBridge,
        isAppInForeground: Bool,
        isFinalCommit: Bool
    ) async throws -> TranslationOutput {
        let cleanJP = japanese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanJP.isEmpty else { throw TranslatorError.emptyInput }

        let selected = settings.translationEngine
        let cacheKey = TranslationLRUCache.normalizedKey(for: cleanJP, engineKey: selected.rawValue)

        if let cached = cache.get(key: cacheKey) {
            if isFinalCommit {
                recordCommittedDialogue(japanese: cleanJP, vietnamese: cached)
            }
            return TranslationOutput(vietnamese: cached, engineBadge: selected.shortBadge)
        }

        let output: TranslationOutput

        switch selected {
        case .auto:
            if isAppInForeground && appleBridge.isPackInstalled,
               let offlineText = try? await appleBridge.translate(cleanJP),
               !offlineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                output = TranslationOutput(vietnamese: offlineText, engineBadge: "APPLE")
            } else {
                let online = try await freeTranslator.translate(japanese: cleanJP)
                output = TranslationOutput(vietnamese: online, engineBadge: "ONLINE")
            }

        case .appleOnDevice:
            if isAppInForeground && appleBridge.isPackInstalled {
                do {
                    let offlineText = try await appleBridge.translate(cleanJP)
                    output = TranslationOutput(vietnamese: offlineText, engineBadge: "APPLE")
                } catch {
                    let fallback = try await freeTranslator.translate(japanese: cleanJP)
                    output = TranslationOutput(vietnamese: fallback, engineBadge: "ONLINE")
                }
            } else {
                // In background PiP mode, Apple's SwiftUI TranslationSession is paused by iOS;
                // seamlessly fall back to Free Online so subtitles never stop while watching YouTube/Safari.
                let fallback = try await freeTranslator.translate(japanese: cleanJP)
                output = TranslationOutput(vietnamese: fallback, engineBadge: "ONLINE")
            }

        case .freeOnline:
            let online = try await freeTranslator.translate(japanese: cleanJP)
            output = TranslationOutput(vietnamese: online, engineBadge: "ONLINE")

        case .gemini, .openAICompatible, .deepL:
            let aiText = try await aiTranslator.translate(
                japanese: cleanJP,
                engine: selected,
                context: contextHistory,
                geminiApiKey: settings.geminiApiKey,
                geminiModel: settings.geminiModel,
                openAIApiKey: settings.openAIApiKey,
                openAIBaseURL: settings.openAIBaseURL,
                openAIModel: settings.openAIModel,
                deepLApiKey: settings.deepLApiKey,
                deepLUseFreeEndpoint: settings.deepLUseFreeEndpoint
            )
            output = TranslationOutput(vietnamese: aiText, engineBadge: selected.shortBadge)
        }

        cache.set(key: cacheKey, value: output.vietnamese)
        if isFinalCommit {
            recordCommittedDialogue(japanese: cleanJP, vietnamese: output.vietnamese)
        }
        return output
    }
}
