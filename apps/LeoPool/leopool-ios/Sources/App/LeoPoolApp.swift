import SwiftUI
import LeogotoPoolKit

@main
struct LeoPoolApp: App {
    @StateObject private var model = PoolAppModel()

    init() {
        PoolTheme.configureUIKitAppearance()
    }

    var body: some Scene {
        WindowGroup {
            PoolRootView()
                .environmentObject(model)
                .environment(\.locale, model.interfaceLocale)
                .preferredColorScheme(.dark)
                .task { model.start() }
        }
    }
}
