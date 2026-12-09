import SwiftUI

@main
struct MobileIDEApp: App {
    @StateObject private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(app.toasts)
                .environmentObject(app.settings)
                .environmentObject(app.projects)
                .environmentObject(app.providers)
                .environmentObject(app.agent)
                .environmentObject(app.terminal)
                .environmentObject(app.cloud)
                .environmentObject(app.git)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                app.settings.saveNow()
                app.workspace?.saveActiveTab()
            }
        }
    }
}
