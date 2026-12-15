import SwiftUI
import LeogotoPoolKit

@main
struct LeoPoolMacApp: App {
    @StateObject private var store = PoolStore()

    var body: some Scene {
        WindowGroup {
            PoolMacView(store: store)
        }
        .defaultSize(width: 920, height: 620)
        .windowResizability(.contentMinSize)
    }
}
