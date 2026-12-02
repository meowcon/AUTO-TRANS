import SwiftUI

enum VideoPlayerSubTab: String, CaseIterable, Identifiable {
    case localFiles = "Video trên máy"
    case webBrowser = "Trình duyệt Web"

    var id: String { rawValue }
}

struct VideoPlayerTabView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var selectedSubTab: VideoPlayerSubTab = .localFiles

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Chế độ phát", selection: $selectedSubTab) {
                    ForEach(VideoPlayerSubTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.top, 6)

                switch selectedSubTab {
                case .localFiles:
                    LocalVideoPlayerView(coordinator: coordinator)
                case .webBrowser:
                    WebVideoBrowserView(coordinator: coordinator)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Phát & Dịch Video")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
