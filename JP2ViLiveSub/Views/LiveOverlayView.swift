import SwiftUI

struct LiveOverlayView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var pipController: PiPSubtitleController

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self._settings = ObservedObject(wrappedValue: coordinator.settings)
        self._pipController = ObservedObject(wrappedValue: coordinator.pipController)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusHeaderCard
                    liveSubtitlePreviewCard

                    if let error = coordinator.errorBanner {
                        errorBannerView(error)
                    }

                    if let pipError = pipController.lastPiPError {
                        errorBannerView(pipError)
                    }

                    captureModeSection
                    primaryActionsSection
                    quickCustomizationSection
                    howToUseCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("JP2Vi Live Sub")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await coordinator.translateManualSample() }
                    } label: {
                        Label("Dịch thử", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
    }

    // MARK: - Status Header

    private var statusHeaderCard: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(statusColor)
                .frame(width: 11, height: 11)
                .shadow(color: statusColor.opacity(0.6), radius: 4)

            VStack(alignment: .leading, spacing: 3) {
                Text(coordinator.statusMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Text("Engine: \(coordinator.activeEngineBadge)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15))
                        .foregroundColor(.accentColor)
                        .clipShape(Capsule())

                    if pipController.isPiPActive {
                        Text("PiP ĐANG NỔI")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.18))
                            .foregroundColor(.green)
                            .clipShape(Capsule())
                    }
                }
            }

            Spacer()

            AudioLevelMeterView(level: coordinator.isPaused ? 0 : coordinator.audioLevel)
                .frame(width: 48, height: 22)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var statusColor: Color {
        if coordinator.isPaused {
            return .orange
        } else if coordinator.isBroadcastConnected || coordinator.isRunning {
            return .green
        } else {
            return .cyan
        }
    }

    // MARK: - Live Subtitle Preview Card

    private var liveSubtitlePreviewCard: some View {
        VStack(spacing: 10) {
            HStack {
                Text("KHUNG PHỤ ĐỀ TRỰC TIẾP")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white.opacity(0.65))
                Spacer()
                if coordinator.isRunning {
                    Button {
                        coordinator.togglePause()
                    } label: {
                        Label(
                            coordinator.isPaused ? "Tiếp tục" : "Tạm dừng",
                            systemImage: coordinator.isPaused ? "play.fill" : "pause.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.15))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                    }
                }
            }

            VStack(spacing: 8) {
                Text(
                    coordinator.activeVietnamese.isEmpty
                        ? "Mở video tiếng Nhật — Lời thoại tiếng Việt sẽ hiển thị tại đây và trong khung nổi PiP"
                        : coordinator.activeVietnamese
                )
                .font(.system(size: 20 * settings.fontSizeScale, weight: .bold))
                .foregroundColor(previewVietnameseColor)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .animation(.easeOut(duration: 0.15), value: coordinator.activeVietnamese)

                if (settings.displayMode == .bilingual || settings.displayMode == .trilingualWithRomaji),
                   !coordinator.activeJapanese.isEmpty {
                    Text(coordinator.activeJapanese)
                        .font(.system(size: 14 * settings.fontSizeScale, weight: .medium))
                        .foregroundColor(previewJapaneseColor)
                        .multilineTextAlignment(.center)
                }

                if settings.displayMode == .trilingualWithRomaji,
                   !coordinator.activeRomaji.isEmpty {
                    Text(coordinator.activeRomaji)
                        .font(.system(size: 12 * settings.fontSizeScale, weight: .regular, design: .monospaced))
                        .foregroundColor(.white.opacity(0.72))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.vertical, 12)
        }
        .padding(16)
        .background(previewCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.accentColor.opacity(0.45), lineWidth: 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private var previewCardBackground: Color {
        switch settings.theme {
        case .cinemaDark:
            return Color(red: 0.09, green: 0.11, blue: 0.17).opacity(settings.backgroundOpacity)
        case .netflixYellow:
            return Color(red: 0.07, green: 0.07, blue: 0.08).opacity(settings.backgroundOpacity)
        case .highContrast:
            return Color.black.opacity(settings.backgroundOpacity)
        case .midnightBlue:
            return Color(red: 0.07, green: 0.13, blue: 0.27).opacity(settings.backgroundOpacity)
        }
    }

    private var previewVietnameseColor: Color {
        switch settings.theme {
        case .cinemaDark, .midnightBlue: return .white
        case .netflixYellow: return Color(red: 1.0, green: 0.86, blue: 0.24)
        case .highContrast: return Color(red: 0.35, green: 0.95, blue: 1.0)
        }
    }

    private var previewJapaneseColor: Color {
        switch settings.theme {
        case .cinemaDark: return Color(red: 0.99, green: 0.83, blue: 0.40)
        case .netflixYellow, .highContrast: return .white.opacity(0.88)
        case .midnightBlue: return Color(red: 0.65, green: 0.85, blue: 1.0)
        }
    }

    // MARK: - Error Banner

    private func errorBannerView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text(message)
                    .font(.footnote)
                    .foregroundColor(.primary)
                Spacer()
                Button {
                    coordinator.errorBanner = nil
                    coordinator.pipController.lastPiPError = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
            }

            if settings.captureMode == .systemBroadcast && !coordinator.appGroupDiagnostic.isAvailable {
                Button("Chuyển sang chế độ Micro / Loa ngoài") {
                    settings.captureMode = .microphone
                    coordinator.errorBanner = nil
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Capture Source Section

    private var captureModeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nguồn Âm Thanh Video")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)

            if AppSettings.isLiteEdition {
                HStack(spacing: 10) {
                    Image(systemName: "mic.circle.fill")
                        .foregroundColor(.accentColor)
                        .font(.title3)
                    Text("Bản Lite (1 App ID): Thu âm qua Micro/Loa ngoài hoặc dùng Tab 'Phát Video' để tách âm trực tiếp.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Picker("Nguồn âm thanh", selection: $settings.captureMode) {
                    ForEach(CaptureMode.allCases) { mode in
                        Text(mode.shortTitle).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: settings.captureMode) { _, _ in
                    if coordinator.isRunning {
                        coordinator.stopLiveSession()
                    }
                }

                Text(settings.captureMode.description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Primary Controls

    private var primaryActionsSection: some View {
        VStack(spacing: 12) {
            // 1. Floating PiP Button
            Button {
                if pipController.isPiPActive {
                    coordinator.stopPiP()
                } else {
                    coordinator.startPiP()
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: pipController.isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            pipController.isPiPActive
                                ? "Đóng Khung Phụ Đề Nổi (PiP)"
                                : "Mở Khung Phụ Đề Nổi (PiP)"
                        )
                        .font(.headline)
                        Text("Cửa sổ nổi đè lên YouTube, Safari, TikTok, Bilibili...")
                            .font(.caption)
                            .opacity(0.88)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .background(
                    pipController.isPiPActive
                        ? Color.orange
                        : Color.accentColor
                )
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Color.accentColor.opacity(0.28), radius: 8, y: 4)
            }

            // 2. Capture Trigger
            if settings.captureMode == .systemBroadcast && !AppSettings.isLiteEdition {
                BroadcastPickerCardButton(
                    showsMicrophoneButton: settings.includeMicInBroadcast,
                    isConnected: coordinator.isBroadcastConnected
                )
            } else {
                Button {
                    Task {
                        if coordinator.isRunning {
                            coordinator.stopLiveSession()
                        } else {
                            await coordinator.startLiveSession()
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: coordinator.isRunning ? "stop.circle.fill" : "mic.fill")
                            .font(.title2)
                        Text(coordinator.isRunning ? "Dừng nghe & dịch" : "Bắt đầu nghe & dịch trực tiếp")
                            .font(.headline)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                    .background(coordinator.isRunning ? Color.red : Color.green)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    // MARK: - Quick Customization

    private var quickCustomizationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tùy chỉnh nhanh khung dịch")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)

            Picker("Kiểu hiển thị", selection: $settings.displayMode) {
                ForEach(SubtitleDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            HStack {
                Text("Cỡ chữ: \(Int(settings.fontSizeScale * 100))%")
                    .font(.footnote)
                    .frame(width: 105, alignment: .leading)
                Slider(value: $settings.fontSizeScale, in: 0.8...1.45, step: 0.05)
            }

            Picker("Tỉ lệ khung PiP", selection: $settings.pipAspectPreset) {
                ForEach(PiPAspectPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .pickerStyle(.menu)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Usage Guide

    private var howToUseCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Cách dùng khi xem app khác (YouTube / Safari / Anime)", systemImage: "info.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.accentColor)

            if settings.captureMode == .systemBroadcast && !AppSettings.isLiteEdition {
                guideStep("1", "Nhấn 'Mở Khung Phụ Đề Nổi (PiP)' để hiện cửa sổ phụ đề.")
                guideStep("2", "Nhấn 'Bắt đầu thu Âm thanh Hệ thống' > Chọn 'JP2Vi Live Audio' > Bắt đầu.")
                guideStep("3", "Mở YouTube, Safari, Bilibili... và phát video tiếng Nhật — phụ đề tiếng Việt sẽ nhảy trực tiếp trong khung nổi!")
            } else {
                guideStep("1", "Nhấn 'Mở Khung Phụ Đề Nổi (PiP)' (hoặc giữ màn hình chia đôi trên iPad).")
                guideStep("2", "Nhấn 'Bắt đầu nghe & dịch trực tiếp' và phát video tiếng Nhật qua loa ngoài.")
                guideStep("3", "Hoặc chuyển sang tab 'Phát Video' để mở file video / trình duyệt web tích hợp sẵn!")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func guideStep(_ num: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 20)
                .background(Color.accentColor.opacity(0.16))
                .foregroundColor(.accentColor)
                .clipShape(Circle())
            Text(text)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }
}

struct AudioLevelMeterView: View {
    let level: Float

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<6, id: \.self) { index in
                let threshold = Float(index + 1) / 6.0 * 0.35
                let isActive = level >= threshold
                RoundedRectangle(cornerRadius: 2)
                    .fill(isActive ? Color.green : Color.secondary.opacity(0.25))
                    .frame(width: 5, height: CGFloat(6 + index * 3))
            }
        }
    }
}
