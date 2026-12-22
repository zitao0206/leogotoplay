import SwiftUI
import LeogotoCoolKit

@main
struct LeogotoPlayApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var library = LibraryStore()
    @StateObject private var auth = AuthStore()

    init() {
        // V6.52：后台播放装机默认开启 —— App 声明了 UIBackgroundModes=audio，
        // 必须默认就能听到声音，否则审核会按 2.5.4 判定「声明了后台音频但听不到」。
        // register 只影响「从未写过该 key」的装机状态，用户手动关掉后仍然是关。
        UserDefaults.standard.register(defaults: [PlaybackPrefs.backgroundPlayKey: true])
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
