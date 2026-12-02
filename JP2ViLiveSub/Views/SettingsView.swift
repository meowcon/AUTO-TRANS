import SwiftUI
import UIKit
import Speech

struct SettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var appleBridge: AppleTranslationBridge
    @ObservedObject private var pipController: PiPSubtitleController

    @State private var connectionTestMessage: String?
    @State private var isTestingConnection: Bool = false

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self._settings = ObservedObject(wrappedValue: coordinator.settings)
        self._appleBridge = ObservedObject(wrappedValue: coordinator.appleTranslationBridge)
        self._pipController = ObservedObject(wrappedValue: coordinator.pipController)
    }

    var body: some View {
        NavigationStack {
            Form {
                speechSection
                translationEngineSection
                appearanceSection
                diagnosticsSection
            }
            .navigationTitle("Cài Đặt")
        }
    }

    // MARK: - Speech Section

    private var speechSection: some View {
        Section {
            Toggle("Ưu tiên nhận dạng tiếng Nhật Offline", isOn: $settings.preferOnDeviceSpeech)

            if !AppSettings.isLiteEdition {
                Toggle("Thu cả Micro khi truyền phát hệ thống", isOn: $settings.includeMicInBroadcast)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Ngắt câu khi ngưng nói: \(String(format: "%.2f", settings.silenceSplitSeconds)) giây")
                    .font(.subheadline)
                Slider(value: $settings.silenceSplitSeconds, in: 0.45...1.80, step: 0.05)
            }

            Button("Xin lại quyền Micro & Nhận dạng giọng nói") {
                Task {
                    _ = await JapaneseSpeechRecognizer.requestAuthorization()
                    _ = await MicrophoneCaptureEngine.requestPermission()
                }
            }
        } header: {
            Text("Nhận dạng Lời thoại (Tiếng Nhật)")
        } footer: {
            Text("Tự động làm mới phiên nhận dạng mỗi 48 giây để chạy liên tục không bị giới hạn 1 phút của iOS.")
        }
    }

    // MARK: - Translation Engine Section

    private var translationEngineSection: some View {
        Section {
            Picker("Bộ máy dịch (JP → VI)", selection: $settings.translationEngine) {
                ForEach(TranslationEngineOption.allCases) { option in
                    Text(option.title).tag(option)
                }
            }

            // Apple On-Device Pack Status
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Gói dịch Apple (iOS 18+)")
                        .font(.subheadline)
                    Spacer()
                    Text(appleBridge.packStatus.displayText)
                        .font(.caption)
                        .foregroundColor(appleBridge.isPackInstalled ? .green : .secondary)
                        .multilineTextAlignment(.trailing)
                }

                if #available(iOS 18.0, *) {
                    HStack(spacing: 12) {
                        Button("Tải / Kiểm tra gói Nhật-Việt") {
                            appleBridge.requestPackDownload()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)

                        Button("Làm mới") {
                            Task { await appleBridge.refreshAvailability() }
                        }
                        .font(.caption)
                    }
                }
            }

            if settings.translationEngine == .gemini {
                SecureField("Gemini API Key", text: $settings.geminiApiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Model (vd: gemini-2.5-flash)", text: $settings.geminiModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else if settings.translationEngine == .openAICompatible {
                SecureField("OpenAI / LLM API Key", text: $settings.openAIApiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Endpoint URL", text: $settings.openAIBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Model (vd: gpt-4o-mini)", text: $settings.openAIModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else if settings.translationEngine == .deepL {
                SecureField("DeepL Auth Key", text: $settings.deepLApiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("Dùng Endpoint Free (api-free.deepl.com)", isOn: $settings.deepLUseFreeEndpoint)
            }

            Button {
                isTestingConnection = true
                connectionTestMessage = nil
                Task {
                    let result = await coordinator.testSelectedEngineConnection()
                    connectionTestMessage = result
                    isTestingConnection = false
                }
            } label: {
                HStack {
                    Text("Kiểm tra kết nối dịch ngay")
                    Spacer()
                    if isTestingConnection {
                        ProgressView()
                    }
                }
            }

            if let msg = connectionTestMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundColor(msg.hasPrefix("Thành công") ? .green : .red)
            }
        } header: {
            Text("Dịch Thuật Nhật → Việt")
        } footer: {
            Text("Chế độ 'Tự động' dùng Apple Offline khi app đang mở trên màn hình (iOS 18+ đã tải gói) và tự chuyển sang Online Miễn phí khi chạy nền PiP.")
        }
    }

    // MARK: - Appearance Section

    private var appearanceSection: some View {
        Section {
            Picker("Chế độ phụ đề", selection: $settings.displayMode) {
                ForEach(SubtitleDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            Picker("Giao diện khung nổi", selection: $settings.theme) {
                ForEach(SubtitleTheme.allCases) { theme in
                    Text(theme.title).tag(theme)
                }
            }

            Picker("Kích thước khung PiP", selection: $settings.pipAspectPreset) {
                ForEach(PiPAspectPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }

            VStack(alignment: .leading) {
                Text("Cỡ chữ: \(Int(settings.fontSizeScale * 100))%")
                    .font(.subheadline)
                Slider(value: $settings.fontSizeScale, in: 0.8...1.45, step: 0.05)
            }

            VStack(alignment: .leading) {
                Text("Độ đậm nền khung nổi: \(Int(settings.backgroundOpacity * 100))%")
                    .font(.subheadline)
                Slider(value: $settings.backgroundOpacity, in: 0.65...1.0, step: 0.05)
            }
        } header: {
            Text("Giao diện Phụ đề & PiP")
        }
    }

    // MARK: - Diagnostics Section

    private var diagnosticsSection: some View {
        let diag = coordinator.appGroupDiagnostic
        let speechDiag = JapaneseSpeechRecognizer.diagnostic()

        return Section {
            diagRow("Phiên bản App", AppSettings.isLiteEdition ? "Lite (1 App ID)" : "Đầy đủ (ReplayKit + PiP)")
            diagRow("Hệ điều hành", "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
            diagRow("Bundle ID", diag.bundleID)
            if !AppSettings.isLiteEdition {
                diagRow("Extension ID", AppGroupConfig.broadcastExtensionBundleID())
                diagRow(
                    "App Group",
                    diag.isAvailable ? (diag.resolvedGroupID ?? "OK") : "Chưa khả dụng (Sideload Free ID)",
                    valueColor: diag.isAvailable ? .green : .orange
                )
            }
            diagRow(
                "Hỗ trợ PiP",
                pipController.isPiPSupported ? "Có" : "Không",
                valueColor: pipController.isPiPSupported ? .green : .red
            )
            diagRow(
                "Speech ja-JP",
                speechDiag.isAvailable ? (speechDiag.supportsOnDevice ? "Có (Hỗ trợ Offline)" : "Có (Cần mạng)") : "Chưa sẵn sàng",
                valueColor: speechDiag.isAvailable ? .green : .orange
            )
            diagRow(
                "Quyền Speech",
                speechStatusLabel(speechDiag.authorizationStatus),
                valueColor: speechDiag.authorizationStatus == .authorized ? .green : .orange
            )

            Button("Làm mới chẩn đoán") {
                coordinator.appGroupDiagnostic = AppGroupConfig.diagnostic()
                Task { await appleBridge.refreshAvailability() }
            }
        } header: {
            Text("Chẩn đoán Hệ thống & Sideload")
        }
    }

    private func diagRow(_ title: String, _ value: String, valueColor: Color = .secondary) -> some View {
        HStack {
            Text(title)
                .font(.footnote)
            Spacer()
            Text(value)
                .font(.footnote.monospaced())
                .foregroundColor(valueColor)
                .multilineTextAlignment(.trailing)
        }
    }

    private func speechStatusLabel(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Đã cấp quyền"
        case .denied: return "Bị từ chối"
        case .restricted: return "Bị giới hạn"
        case .notDetermined: return "Chưa hỏi"
        @unknown default: return "Không rõ"
        }
    }
}
