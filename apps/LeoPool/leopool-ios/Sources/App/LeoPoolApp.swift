import SwiftUI
import LeogotoPoolKit

@main
struct LeoPoolApp: App {
    @StateObject private var model = PoolAppModel()

    var body: some Scene {
        WindowGroup {
            PoolRootView()
                .environmentObject(model)
                .task { model.start() }
        }
    }
}
