import SwiftUI
import LeogotoPlayCore

@main
struct LeogotoPlayApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var library = LibraryStore()
    @StateObject private var auth = AuthStore()

    init() {
        // V6.7.19：全 App 固定黑色系，跟 Mac 端同一套 canvas / surface
        Theme.configureUIKitAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(library)
                .environmentObject(auth)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
    }
}
