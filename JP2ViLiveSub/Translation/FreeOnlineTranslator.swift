import Foundation

enum TranslatorError: LocalizedError {
    case emptyInput
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case invalidResponse
    case missingAPIKey(String)
    case offlinePackUnavailable

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "Không có nội dung tiếng Nhật để dịch."
        case .invalidURL:
            return "URL dịch vụ dịch không hợp lệ."
        case .httpError(let code, let message):
            return "Lỗi dịch vụ (\(code)): \(message)"
        case .invalidResponse:
            return "Không phân tích được kết quả dịch từ máy chủ."
        case .missingAPIKey(let provider):
            return "Chưa nhập API key cho \(provider) trong Cài đặt."
        case .offlinePackUnavailable:
            return "Chưa tải gói ngôn ngữ Nhật-Việt trên máy hoặc app đang ở nền."
        }
    }
}

/// Zero-key online Japanese -> Vietnamese translator using Google Translate GTX endpoint
/// with automatic fallback to MyMemory Translation API.
final class FreeOnlineTranslator {
    private let session: URLSession

    private static let rfc3986Allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    init(session: URLSession = .shared) {
        self.session = session
    }

    func translate(japanese: String) async throws -> String {
        let trimmed = japanese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslatorError.emptyInput }

        do {
            let gtxResult = try await translateWithGoogleGTX(trimmed)
            if !gtxResult.isEmpty {
                return gtxResult
            }
        } catch {
            // Fall through to MyMemory backup
        }

        let backupResult = try await translateWithMyMemory(trimmed)
        guard !backupResult.isEmpty else {
            throw TranslatorError.invalidResponse
        }
        return backupResult
    }

    private func translateWithGoogleGTX(_ text: String) async throws -> String {
        let encoded = Self.encodeQueryValue(text)
        let urlString = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=ja&tl=vi&dt=t&q=\(encoded)"
        guard let url = URL(string: urlString) else {
            throw TranslatorError.invalidURL
        }

        var request = URLRequest(url: url, timeoutInterval: 6.0)
        request.httpMethod = "GET"
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TranslatorError.httpError(statusCode: http.statusCode, message: "Google GTX")
        }

        guard let parsed = Self.parseGoogleGTXResponse(data) else {
            throw TranslatorError.invalidResponse
        }
        return parsed
    }

    private func translateWithMyMemory(_ text: String) async throws -> String {
        let encoded = Self.encodeQueryValue(text)
        let urlString = "https://api.mymemory.translated.net/get?q=\(encoded)&langpair=ja%7Cvi"
        guard let url = URL(string: urlString) else {
            throw TranslatorError.invalidURL
        }

        var request = URLRequest(url: url, timeoutInterval: 7.0)
        request.httpMethod = "GET"

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TranslatorError.httpError(statusCode: http.statusCode, message: "MyMemory")
        }

        guard let parsed = Self.parseMyMemoryResponse(data) else {
            throw TranslatorError.invalidResponse
        }
        return parsed
    }

    static func encodeQueryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: rfc3986Allowed) ?? ""
    }

    /// Parses Google Translate `translate_a/single?dt=t` nested array response,
    /// concatenating all translated sentence segments cleanly.
    static func parseGoogleGTXResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [Any] else {
            return nil
        }

        var pieces: [String] = []
        for item in segments {
            if let pair = item as? [Any],
               let translated = pair.first as? String,
               !translated.isEmpty {
                pieces.append(translated)
            }
        }

        let joined = pieces.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    static func parseMyMemoryResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let statusNum = root["responseStatus"] as? Int, statusNum != 200 {
            return nil
        }

        guard let responseData = root["responseData"] as? [String: Any],
              let translated = responseData["translatedText"] as? String else {
            return nil
        }

        let cleaned = decodeBasicHTMLEntities(translated)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func decodeBasicHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}
