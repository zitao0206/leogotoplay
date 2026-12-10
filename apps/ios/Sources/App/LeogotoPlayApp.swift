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
        // 进程启动时不会存在进行中的导入，清掉上次崩溃 / 被系统杀掉留下的暂存文件。
        Task.detached(priority: .utility) {
            VideoImporter.purgeStagingDirectory()
        }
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
