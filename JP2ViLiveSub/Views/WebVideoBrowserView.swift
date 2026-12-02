import SwiftUI
import WebKit

@MainActor
final class WebBrowserViewModel: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var urlInput: String = "https://www.youtube.com"
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var isLoading: Bool = false

    let webView: WKWebView

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // Prevent embedded HTML5 video from hijacking our PiP floating subtitle window
        config.allowsPictureInPictureMediaPlayback = false

        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        self.webView = view
        super.init()
        view.navigationDelegate = self
        load(urlString: urlInput)
    }

    func load(urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let targetString: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            targetString = trimmed
        } else if trimmed.contains(".") && !trimmed.contains(" ") {
            targetString = "https://\(trimmed)"
        } else {
            let query = FreeOnlineTranslator.encodeQueryValue(trimmed)
            targetString = "https://www.youtube.com/results?search_query=\(query)"
        }

        if let url = URL(string: targetString) {
            webView.load(URLRequest(url: url))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in
            self.isLoading = true
            self.updateNavigationFlags()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.isLoading = false
            if let current = webView.url?.absoluteString {
                self.urlInput = current
            }
            self.updateNavigationFlags()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.isLoading = false
            self.updateNavigationFlags()
        }
    }

    private func updateNavigationFlags() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct WebVideoBrowserView: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var browserVM = WebBrowserViewModel()

    private let quickSites: [(title: String, url: String)] = [
        ("YouTube", "https://m.youtube.com"),
        ("NHK News", "https://www3.nhk.or.jp/news/"),
        ("Bilibili", "https://m.bilibili.com"),
        ("Niconico", "https://sp.nicovideo.jp"),
        ("TVer", "https://tver.jp")
    ]

    var body: some View {
        VStack(spacing: 8) {
            addressBar
            quickSiteChips

            ZStack(alignment: .bottom) {
                WebViewRepresentable(webView: browserVM.webView)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                dockedSubtitleOverlay
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var addressBar: some View {
        HStack(spacing: 8) {
            Button { browserVM.webView.goBack() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!browserVM.canGoBack)

            Button { browserVM.webView.goForward() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!browserVM.canGoForward)

            TextField("Nhập URL hoặc tìm YouTube...", text: $browserVM.urlInput)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit {
                    browserVM.load(urlString: browserVM.urlInput)
                }

            Button {
                if browserVM.isLoading {
                    browserVM.webView.stopLoading()
                } else {
                    browserVM.webView.reload()
                }
            } label: {
                Image(systemName: browserVM.isLoading ? "xmark" : "arrow.clockwise")
            }
        }
    }

    private var quickSiteChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(quickSites, id: \.title) { site in
                    Button(site.title) {
                        browserVM.urlInput = site.url
                        browserVM.load(urlString: site.url)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(Capsule())
                }
            }
        }
    }

    private var dockedSubtitleOverlay: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(coordinator.isRunning ? Color.green : Color.cyan)
                    .frame(width: 8, height: 8)
                Text(coordinator.isRunning ? "Đang dịch web video" : "Bật dịch ngay trên trang web")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.white.opacity(0.8))
                Spacer()

                if coordinator.settings.captureMode == .systemBroadcast && !AppSettings.isLiteEdition {
                    BroadcastPickerRepresentable(showsMicrophoneButton: coordinator.settings.includeMicInBroadcast)
                        .frame(width: 34, height: 28)
                } else {
                    Button(coordinator.isRunning ? "Dừng" : "Bắt đầu") {
                        Task {
                            if coordinator.isRunning {
                                coordinator.stopLiveSession()
                            } else {
                                await coordinator.startLiveSession()
                            }
                        }
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(coordinator.isRunning ? Color.red : Color.green)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
            }

            Text(
                coordinator.activeVietnamese.isEmpty
                    ? "Phát video tiếng Nhật và bật thu âm thanh để xem phụ đề tiếng Việt tại đây."
                    : coordinator.activeVietnamese
            )
            .font(.system(size: 16 * coordinator.settings.fontSizeScale, weight: .bold))
            .foregroundColor(.white)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)

            if coordinator.settings.displayMode != .vietnameseOnly,
               !coordinator.activeJapanese.isEmpty {
                Text(coordinator.activeJapanese)
                    .font(.system(size: 12 * coordinator.settings.fontSizeScale))
                    .foregroundColor(Color(red: 0.99, green: 0.83, blue: 0.40))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(8)
    }
}
