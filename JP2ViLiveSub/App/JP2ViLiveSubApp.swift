import SwiftUI

@main
struct JP2ViLiveSubApp: App {
    @StateObject private var coordinator = AppCoordinator()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainTabView(coordinator: coordinator)
                .modifier(AppleTranslationHostModifier(bridge: coordinator.appleTranslationBridge))
                .onChange(of: scenePhase) { _, newPhase in
                    coordinator.handleScenePhaseChange(newPhase)
                }
        }
    }
}
