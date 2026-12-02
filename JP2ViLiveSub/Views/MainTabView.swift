import SwiftUI

struct MainTabView: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        ZStack {
            // Keep AVSampleBufferDisplayLayer mounted permanently in a live window across all tabs
            PiPAnchorView(controller: coordinator.pipController)
                .frame(width: 320, height: 134)
                .opacity(0.01)
                .allowsHitTesting(false)

            TabView {
                LiveOverlayView(coordinator: coordinator)
                    .tabItem {
                        Label("Dịch Nổi", systemImage: "captions.bubble.fill")
                    }

                VideoPlayerTabView(coordinator: coordinator)
                    .tabItem {
                        Label("Phát Video", systemImage: "play.rectangle.fill")
                    }

                TranscriptHistoryView(coordinator: coordinator)
                    .tabItem {
                        Label("Lịch Sử", systemImage: "text.bubble.fill")
                    }

                SettingsView(coordinator: coordinator)
                    .tabItem {
                        Label("Cài Đặt", systemImage: "gearshape.fill")
                    }
            }
        }
    }
}
