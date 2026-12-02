import Foundation

struct DialogueContextPair: Equatable {
    let japanese: String
    let vietnamese: String
}

/// High-accuracy contextual Japanese -> Vietnamese translator supporting
/// Google Gemini, OpenAI-compatible Chat Completions (OpenAI / Groq / DeepSeek / local LLM),
/// and DeepL API.
final class CustomAITranslator {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func translate(
        japanese: String,
        engine: TranslationEngineOption,
        context: [DialogueContextPair],
        geminiApiKey: String,
        geminiModel: String,
        openAIApiKey: String,
        openAIBaseURL: String,
        openAIModel: String,
        deepLApiKey: String,
        deepLUseFreeEndpoint: Bool
    ) async throws -> String {
        let trimmed = japanese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslatorError.emptyInput }

        switch engine {
        case .gemini:
            return try await translateWithGemini(
                text: trimmed,
                context: context,
                apiKey: geminiApiKey,
                model: geminiModel
            )
        case .openAICompatible:
            return try await translateWithOpenAI(
                text: trimmed,
                context: context,
                apiKey: openAIApiKey,
                baseURLString: openAIBaseURL,
                model: openAIModel
            )
        case .deepL:
            return try await translateWithDeepL(
                text: trimmed,
                apiKey: deepLApiKey,
                useFreeEndpoint: deepLUseFreeEndpoint
            )
        case .auto, .freeOnline, .appleOnDevice:
            throw TranslatorError.invalidResponse
        }
    }

    // MARK: - Prompt Builder

    private func buildPrompt(text: String, context: [DialogueContextPair]) -> String {
        var lines: [String] = [
            "Dịch câu thoại tiếng Nhật sau sang tiếng Việt tự nhiên, ngắn gọn, đúng ngữ cảnh video/anime/hội thoại.",
            "CHỈ trả về bản dịch tiếng Việt, KHÔNG giải thích, KHÔNG ngoặc kép."
        ]

        let recent = context.suffix(3)
        if !recent.isEmpty {
            lines.append("\nNgữ cảnh các câu ngay trước:")
            for pair in recent {
                lines.append("- JP: \(pair.japanese) -> VI: \(pair.vietnamese)")
            }
        }

        lines.append("\nCâu cần dịch:\n\(text)")
        return lines.joined(separator: "\n")
    }

    // MARK: - Gemini

    private func translateWithGemini(
        text: String,
        context: [DialogueContextPair],
        apiKey: String,
        model: String
    ) async throws -> String {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { throw TranslatorError.missingAPIKey("Gemini") }

        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-2.5-flash"
            : model.trimmingCharacters(in: .whitespacesAndNewlines)
        let encodedKey = FreeOnlineTranslator.encodeQueryValue(cleanKey)
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(cleanModel):generateContent?key=\(encodedKey)"
        guard let url = URL(string: urlString) else { throw TranslatorError.invalidURL }

        let prompt = buildPrompt(text: text, context: context)
        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": prompt]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.2,
                "maxOutputTokens": 256
            ]
        ]

        var request = URLRequest(url: url, timeoutInterval: 10.0)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errMsg = extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslatorError.httpError(statusCode: http.statusCode, message: errMsg)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let output = parts.first?["text"] as? String else {
            throw TranslatorError.invalidResponse
        }

        return cleanOutput(output)
    }

    // MARK: - OpenAI-Compatible

    private func translateWithOpenAI(
        text: String,
        context: [DialogueContextPair],
        apiKey: String,
        baseURLString: String,
        model: String
    ) async throws -> String {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { throw TranslatorError.missingAPIKey("OpenAI / LLM") }

        let trimmedURL = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = trimmedURL.isEmpty ? "https://api.openai.com/v1/chat/completions" : trimmedURL
        guard let url = URL(string: urlString) else { throw TranslatorError.invalidURL }

        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gpt-4o-mini"
            : model.trimmingCharacters(in: .whitespacesAndNewlines)

        let prompt = buildPrompt(text: text, context: context)
        let body: [String: Any] = [
            "model": cleanModel,
            "temperature": 0.2,
            "max_tokens": 256,
            "messages": [
                [
                    "role": "system",
                    "content": "Bạn là thông dịch viên phụ đề phim/video Nhật-Việt theo thời gian thực. Chỉ trả về câu dịch tiếng Việt tự nhiên, súc tích."
                ],
                [
                    "role": "user",
                    "content": prompt
                ]
            ]
        ]

        var request = URLRequest(url: url, timeoutInterval: 10.0)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errMsg = extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslatorError.httpError(statusCode: http.statusCode, message: errMsg)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let output = message["content"] as? String else {
            throw TranslatorError.invalidResponse
        }

        return cleanOutput(output)
    }

    // MARK: - DeepL

    private func translateWithDeepL(
        text: String,
        apiKey: String,
        useFreeEndpoint: Bool
    ) async throws -> String {
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { throw TranslatorError.missingAPIKey("DeepL") }

        let autoDetectFree = cleanKey.hasSuffix(":fx")
        let endpoint = (useFreeEndpoint || autoDetectFree)
            ? "https://api-free.deepl.com/v2/translate"
            : "https://api.deepl.com/v2/translate"
        guard let url = URL(string: endpoint) else { throw TranslatorError.invalidURL }

        let body: [String: Any] = [
            "text": [text],
            "source_lang": "JA",
            "target_lang": "VI"
        ]

        var request = URLRequest(url: url, timeoutInterval: 8.0)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("DeepL-Auth-Key \(cleanKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errMsg = extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslatorError.httpError(statusCode: http.statusCode, message: errMsg)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let translations = json["translations"] as? [[String: Any]],
              let output = translations.first?["text"] as? String else {
            throw TranslatorError.invalidResponse
        }

        return cleanOutput(output)
    }

    private func cleanOutput(_ raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.hasPrefix("\""), result.hasSuffix("\""), result.count >= 2 {
            result = String(result.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private func extractErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let errObj = json["error"] as? [String: Any], let msg = errObj["message"] as? String {
            return msg
        }
        if let msg = json["message"] as? String {
            return msg
        }
        return nil
    }
}
