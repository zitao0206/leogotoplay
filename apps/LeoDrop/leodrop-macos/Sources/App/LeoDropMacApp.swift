import AppKit
import SwiftUI
import LeogotoDropKit

@main
struct LeoDropMacApp: App {
    init() {
        // 视觉对齐 LeoCool：整个 App 固定深色，不跟随系统浅色。
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        // Kit 只给词表键，取词走 App 的界面语言。
        DropL10n.localize = {
            DropL10n.locale = Locale(identifier: DropLanguageStore.drop.current.bundleCode)
            return DropL($0)
        }
    }

    /// 进程启动时刻，用来识别「系统恢复出来的窗口」。
    static let launchedAt = Date()

    @StateObject private var state = DropAppState()
    @ObservedObject private var language = DropLanguageStore.drop

    var body: some Scene {
        WindowGroup("LeoDrop", id: "main") {
            DropRootView()
                .environmentObject(state)
                .environment(\.locale, language.current.locale)
                .id(language.current)
                .tint(DropTheme.accent)
                .background(
                    DropWindowConfigurator { window in
                        window.backgroundColor = NSColor(DropTheme.canvas)
                        window.titlebarAppearsTransparent = true
                        window.titlebarSeparatorStyle = .none
                        DropWindowCorners.apply(to: window)
                    }
                )
        }
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .defaultSize(width: 1_180, height: 730)

        Window(DropL("投递"), id: "compose") {
            DropComposeView()
                .environmentObject(state)
                .environment(\.locale, language.current.locale)
                .id(language.current)
                .tint(DropTheme.accent)
                .background(
                    DropWindowConfigurator { window in
                        window.isRestorable = false
                        // SwiftUI 会在下次启动时把这个窗口恢复出来，表现为开机就弹一个
                        // 空投递框。刚启动的几秒内出现的这个窗一定是恢复来的，直接收起。
                        if Date().timeIntervalSince(LeoDropMacApp.launchedAt) < 4 {
                            window.orderOut(nil)
                        }
                    }
                )
        }
        .defaultSize(width: 440, height: 360)
        .windowResizability(.contentSize)

        MenuBarExtra {
            DropMenuBarView()
                .environmentObject(state)
                .environment(\.locale, language.current.locale)
                .id(language.current)
                .tint(DropTheme.accent)
        } label: {
            Label("LeoDrop", systemImage: "tray.and.arrow.down.fill")
        }
        .menuBarExtraStyle(.window)

        Settings {
            DropSettingsView()
                .environmentObject(state)
                .environment(\.locale, language.current.locale)
                .id(language.current)
                .tint(DropTheme.accent)
        }
    }
}
