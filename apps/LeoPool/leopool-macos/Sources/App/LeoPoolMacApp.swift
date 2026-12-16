import SwiftUI

@main
struct LeoPoolMacApp: App {
    /// 进程启动时刻，用来识别「系统恢复出来的窗口」。
    static let launchedAt = Date()

    @StateObject private var state = PoolAppState()

    var body: some Scene {
        WindowGroup("LeoPool", id: "main") {
            PoolRootView()
                .environmentObject(state)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1_180, height: 730)

        Window("投递", id: "compose") {
            PoolComposeView()
                .environmentObject(state)
                .background(
                    PoolWindowConfigurator { window in
                        window.isRestorable = false
                        // SwiftUI 会在下次启动时把这个窗口恢复出来，表现为开机就弹一个
                        // 空投递框。刚启动的几秒内出现的这个窗一定是恢复来的，直接收起。
                        if Date().timeIntervalSince(LeoPoolMacApp.launchedAt) < 4 {
                            window.orderOut(nil)
                        }
                    }
                )
        }
        .defaultSize(width: 440, height: 360)
        .windowResizability(.contentSize)

        MenuBarExtra {
            PoolMenuBarView()
                .environmentObject(state)
        } label: {
            Label("LeoPool", systemImage: "tray.and.arrow.down.fill")
        }
        .menuBarExtraStyle(.window)

        Settings {
            PoolSettingsView()
                .environmentObject(state)
        }
    }
}
