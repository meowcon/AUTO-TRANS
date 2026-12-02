import Foundation
import CoreGraphics
import SwiftUI

enum CaptureMode: String, CaseIterable, Identifiable, Codable {
    case systemBroadcast = "system_broadcast"
    case microphone = "microphone"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .systemBroadcast:
            return "Âm thanh Hệ thống (App khác)"
        case .microphone:
            return "Micro / Loa ngoài"
        }
    }

    var shortTitle: String {
        switch self {
        case .systemBroadcast:
            return "App khác (PiP)"
        case .microphone:
            return "Micro / Loa"
        }
    }

    var description: String {
        switch self {
        case .systemBroadcast:
            return "Thu trực tiếp âm thanh từ YouTube, Safari, Bilibili, TikTok... ngay cả khi đeo tai nghe."
        case .microphone:
            return "Thu âm thanh qua micro iPhone/iPad (hợp khi phát loa ngoài, TV hoặc dùng bản Lite)."
        }
    }
}

enum TranslationEngineOption: String, CaseIterable, Identifiable, Codable {
    case auto = "auto"
    case freeOnline = "free_online"
    case appleOnDevice = "apple_on_device"
    case gemini = "gemini"
    case openAICompatible = "openai_compatible"
    case deepL = "deepl"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto:
            return "Tự động (Khuyên dùng)"
        case .freeOnline:
            return "Online Miễn phí"
        case .appleOnDevice:
            return "Apple Offline (iOS 18+)"
        case .gemini:
            return "Gemini AI (Ngữ cảnh mượt)"
        case .openAICompatible:
            return "OpenAI / Custom LLM"
        case .deepL:
            return "DeepL API"
        }
    }

    var shortBadge: String {
        switch self {
        case .auto: return "AUTO"
        case .freeOnline: return "FREE"
        case .appleOnDevice: return "APPLE"
        case .gemini: return "GEMINI"
        case .openAICompatible: return "LLM"
        case .deepL: return "DEEPL"
        }
    }
}

enum SubtitleDisplayMode: String, CaseIterable, Identifiable, Codable {
    case vietnameseOnly = "vi_only"
    case bilingual = "bilingual"
    case trilingualWithRomaji = "trilingual"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vietnameseOnly: return "Chỉ Tiếng Việt"
        case .bilingual: return "Song ngữ (Việt + Nhật)"
        case .trilingualWithRomaji: return "Việt + Nhật + Romaji"
        }
    }
}

enum PiPAspectPreset: String, CaseIterable, Identifiable, Codable {
    case wideBar = "wide_bar"
    case standard = "standard"
    case compact = "compact"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wideBar: return "Thanh ngang rộng (2.4:1)"
        case .standard: return "Chuẩn 16:9 (Dễ đọc)"
        case .compact: return "Thanh gọn (2.4:1)"
        }
    }

    var pixelSize: CGSize {
        switch self {
        case .wideBar: return CGSize(width: 960, height: 400)
        case .standard: return CGSize(width: 960, height: 540)
        case .compact: return CGSize(width: 768, height: 320)
        }
    }
}

enum SubtitleTheme: String, CaseIterable, Identifiable, Codable {
    case cinemaDark = "cinema_dark"
    case netflixYellow = "netflix_yellow"
    case highContrast = "high_contrast"
    case midnightBlue = "midnight_blue"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cinemaDark: return "Rạp phim (Trắng / Vàng dịu)"
        case .netflixYellow: return "Vàng Phụ Đề (Chữ vàng đậm)"
        case .highContrast: return "Tương phản cao (Cyan)"
        case .midnightBlue: return "Xanh Đêm (Navy)"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static var isLiteEdition: Bool {
        #if LITE_NO_EXTENSION
        return true
        #else
        return false
        #endif
    }

    private enum Keys {
        static let captureMode = "jp2vi.settings.captureMode"
        static let translationEngine = "jp2vi.settings.translationEngine"
        static let displayMode = "jp2vi.settings.displayMode"
        static let pipAspectPreset = "jp2vi.settings.pipAspectPreset"
        static let theme = "jp2vi.settings.theme"
        static let fontSizeScale = "jp2vi.settings.fontSizeScale"
        static let backgroundOpacity = "jp2vi.settings.backgroundOpacity"
        static let preferOnDeviceSpeech = "jp2vi.settings.preferOnDeviceSpeech"
        static let includeMicInBroadcast = "jp2vi.settings.includeMicInBroadcast"
        static let silenceSplitSeconds = "jp2vi.settings.silenceSplitSeconds"
        static let geminiModel = "jp2vi.settings.geminiModel"
        static let openAIBaseURL = "jp2vi.settings.openAIBaseURL"
        static let openAIModel = "jp2vi.settings.openAIModel"
        static let deepLUseFreeEndpoint = "jp2vi.settings.deepLUseFreeEndpoint"

        static let keychainGeminiKey = "jp2vi.keychain.gemini"
        static let keychainOpenAIKey = "jp2vi.keychain.openai"
        static let keychainDeepLKey = "jp2vi.keychain.deepl"
    }

    private let defaults = UserDefaults.standard

    @Published var captureMode: CaptureMode {
        didSet { defaults.set(captureMode.rawValue, forKey: Keys.captureMode) }
    }

    @Published var translationEngine: TranslationEngineOption {
        didSet { defaults.set(translationEngine.rawValue, forKey: Keys.translationEngine) }
    }

    @Published var displayMode: SubtitleDisplayMode {
        didSet { defaults.set(displayMode.rawValue, forKey: Keys.displayMode) }
    }

    @Published var pipAspectPreset: PiPAspectPreset {
        didSet { defaults.set(pipAspectPreset.rawValue, forKey: Keys.pipAspectPreset) }
    }

    @Published var theme: SubtitleTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    @Published var fontSizeScale: Double {
        didSet { defaults.set(fontSizeScale, forKey: Keys.fontSizeScale) }
    }

    @Published var backgroundOpacity: Double {
        didSet { defaults.set(backgroundOpacity, forKey: Keys.backgroundOpacity) }
    }

    @Published var preferOnDeviceSpeech: Bool {
        didSet { defaults.set(preferOnDeviceSpeech, forKey: Keys.preferOnDeviceSpeech) }
    }

    @Published var includeMicInBroadcast: Bool {
        didSet {
            defaults.set(includeMicInBroadcast, forKey: Keys.includeMicInBroadcast)
            AppGroupConfig.sharedDefaults()?.set(
                includeMicInBroadcast,
                forKey: AppGroupConfig.includeMicInBroadcastKey
            )
        }
    }

    @Published var silenceSplitSeconds: Double {
        didSet { defaults.set(silenceSplitSeconds, forKey: Keys.silenceSplitSeconds) }
    }

    @Published var geminiModel: String {
        didSet { defaults.set(geminiModel, forKey: Keys.geminiModel) }
    }

    @Published var openAIBaseURL: String {
        didSet { defaults.set(openAIBaseURL, forKey: Keys.openAIBaseURL) }
    }

    @Published var openAIModel: String {
        didSet { defaults.set(openAIModel, forKey: Keys.openAIModel) }
    }

    @Published var deepLUseFreeEndpoint: Bool {
        didSet { defaults.set(deepLUseFreeEndpoint, forKey: Keys.deepLUseFreeEndpoint) }
    }

    @Published var geminiApiKey: String {
        didSet { KeychainHelper.save(geminiApiKey, forKey: Keys.keychainGeminiKey) }
    }

    @Published var openAIApiKey: String {
        didSet { KeychainHelper.save(openAIApiKey, forKey: Keys.keychainOpenAIKey) }
    }

    @Published var deepLApiKey: String {
        didSet { KeychainHelper.save(deepLApiKey, forKey: Keys.keychainDeepLKey) }
    }

    init() {
        let defaultCapture: CaptureMode = Self.isLiteEdition ? .microphone : .systemBroadcast
        if let raw = defaults.string(forKey: Keys.captureMode),
           let loaded = CaptureMode(rawValue: raw) {
            self.captureMode = Self.isLiteEdition ? .microphone : loaded
        } else {
            self.captureMode = defaultCapture
        }

        self.translationEngine = TranslationEngineOption(
            rawValue: defaults.string(forKey: Keys.translationEngine) ?? ""
        ) ?? .auto

        self.displayMode = SubtitleDisplayMode(
            rawValue: defaults.string(forKey: Keys.displayMode) ?? ""
        ) ?? .bilingual

        self.pipAspectPreset = PiPAspectPreset(
            rawValue: defaults.string(forKey: Keys.pipAspectPreset) ?? ""
        ) ?? .wideBar

        self.theme = SubtitleTheme(
            rawValue: defaults.string(forKey: Keys.theme) ?? ""
        ) ?? .cinemaDark

        let storedFontScale = defaults.object(forKey: Keys.fontSizeScale) as? Double
        self.fontSizeScale = storedFontScale ?? 1.0

        let storedOpacity = defaults.object(forKey: Keys.backgroundOpacity) as? Double
        self.backgroundOpacity = storedOpacity ?? 0.90

        let storedOnDevice = defaults.object(forKey: Keys.preferOnDeviceSpeech) as? Bool
        self.preferOnDeviceSpeech = storedOnDevice ?? true

        let storedIncludeMic = defaults.object(forKey: Keys.includeMicInBroadcast) as? Bool
        self.includeMicInBroadcast = storedIncludeMic ?? false

        let storedSilence = defaults.object(forKey: Keys.silenceSplitSeconds) as? Double
        self.silenceSplitSeconds = storedSilence ?? 0.85

        self.geminiModel = defaults.string(forKey: Keys.geminiModel) ?? "gemini-2.5-flash"
        self.openAIBaseURL = defaults.string(forKey: Keys.openAIBaseURL) ?? "https://api.openai.com/v1/chat/completions"
        self.openAIModel = defaults.string(forKey: Keys.openAIModel) ?? "gpt-4o-mini"

        let storedDeepLFree = defaults.object(forKey: Keys.deepLUseFreeEndpoint) as? Bool
        self.deepLUseFreeEndpoint = storedDeepLFree ?? true

        self.geminiApiKey = KeychainHelper.read(forKey: Keys.keychainGeminiKey)
        self.openAIApiKey = KeychainHelper.read(forKey: Keys.keychainOpenAIKey)
        self.deepLApiKey = KeychainHelper.read(forKey: Keys.keychainDeepLKey)
    }
}
