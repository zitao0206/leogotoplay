import AppKit
import SwiftUI
import LeogotoCoolKit

@main
struct LeogotoPlayMacApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var auth = AuthStore()
    @NSApplicationDelegateAdaptor(MacDocumentOpenDelegate.self) private var documentOpenDelegate

    init() {
        // V2.0：整个 App 走深色外观（黑底 + 暖红点缀），和 Cut 页的黑红主视觉一致
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)

        // 「显示文件扩展名」改成「隐藏文件扩展名」，老用户的旧开关在这里翻译一次
        MacLibraryDisplayPrefs.migrateLegacyIfNeeded()

        Self.purgeStaleTemporaryArtifacts()

        // V4.1.0：退出 App 时兜底清掉 Cut 各功能留在临时目录的成品（窗口没关就直接退出的情况）
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            let fm = FileManager.default
            let temp = fm.temporaryDirectory
            guard let items = try? fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) else { return }
            for url in items {
                let name = url.lastPathComponent
                guard Self.isTemporaryArtifactName(name) else { continue }
                try? fm.removeItem(at: url)
            }
            VideoImporter.purgeStagingDirectory()
        }
    }

    private static func isTemporaryArtifactName(_ name: String) -> Bool {
        name.hasPrefix("mac-split-")
            || name.hasPrefix("mac-face-mask")
            || name.hasPrefix("LeogotoPlay-export-")
            || name.hasPrefix("mac-text-extract-audio-")
            || name.hasPrefix("import-")
    }

    /// 清理异常退出 / 旧版本残留的临时视频。只动本 App 命名的文件，且跳过 1 小时内的新文件，
    /// 避免误删另一个仍在运行的 Debug 实例正在写的结果。
    private static func purgeStaleTemporaryArtifacts() {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory
        guard let items = try? fm.contentsOfDirectory(
            at: temp,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for url in items where isTemporaryArtifactName(url.lastPathComponent) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified >= cutoff { continue }
            try? fm.removeItem(at: url)
        }
        VideoImporter.purgeStagingDirectory()
    }

    var body: some Scene {
        Window("LeoCool", id: "main") {
            MacRootView()
                .environmentObject(library)
                .environmentObject(auth)
                .tint(MacTheme.accent)
                .frame(minWidth: 980, minHeight: 640)
                .background(MacWindowChromeConfigurator())
                .overlay(MacMainWindowRegistrar())
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button(T("导入视频…")) {
                    NotificationCenter.default.post(name: .macImportVideo, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            }
        }
    }
}

/// 顶部标题栏原来透出系统窗口材质（灰），这里把窗口底色刷成纯黑、标题栏透明，
/// 侧栏/标题栏与页面画布连成一片黑。
private struct MacWindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { configure(view.window) }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.backgroundColor = NSColor(red: 0.059, green: 0.059, blue: 0.067, alpha: 1)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // 仅主窗口的红色按钮最小化，保留辅助窗口和退出命令的默认行为。
        if let close = window.standardWindowButton(.closeButton) {
            close.target = window
            close.action = #selector(NSWindow.performMiniaturize(_:))
        }
    }
}

extension Notification.Name {
    static let macImportVideo = Notification.Name("leogotoplay.mac.importVideo")
    /// Finder「打开方式」送进来的音视频文件
    static let macOpenMediaURLs = Notification.Name("leogotoplay.mac.openMediaURLs")
}

/// 主窗口被用户关掉后，SwiftUI 的单 `Window` 场景不会因为 `open -a` / Dock 点击自动重建；
/// 这里在主窗口还活着时把 `openWindow(id:)` 存下来，reopen 时用它把主窗口叫回来。
@MainActor
final class MacWindowRouter {
    static let shared = MacWindowRouter()
    var openMainWindow: (() -> Void)?
}

private struct MacMainWindowRegistrar: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                MacWindowRouter.shared.openMainWindow = { openWindow(id: "main") }
            }
    }
}

/// 接收 Finder / LaunchServices 通过「打开方式」送来的文件。
/// 只负责排队，等 MacRootView 起来后统一交给播放器窗口。
final class MacDocumentOpenDelegate: NSObject, NSApplicationDelegate {
    /// Dock 点击 / 「打开方式」触发的 reopen 默认会让 WindowGroup 再开一个主窗口。
    /// 有可见窗口时直接聚焦现有窗口并拦截新场景，避免每次打开视频都多出一个 Library 窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard flag else { return true }
        // 只拦「主窗口已经开着」的情况：此时聚焦现有主窗口，避免 WindowGroup 再生成一个。
        // 如果只剩播放器窗口（主窗口被用户关掉），仍然交给 SwiftUI 重建主窗口。
        if let main = sender.windows.first(where: {
            $0.identifier?.rawValue == "main" && $0.canBecomeMain
        }) {
            if main.isMiniaturized { main.deminiaturize(nil) }
            main.makeKeyAndOrderFront(nil)
            return false
        }
        // 只剩播放器等副窗口时，主动把主窗口重新开出来；还没拿 `openWindow` 就交给系统默认处理。
        if let openMainWindow = MacWindowRouter.shared.openMainWindow {
            openMainWindow()
            sender.activate(ignoringOtherApps: true)
            return false
        }
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        MacOpenFileRouter.shared.enqueue(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MacOpenFileRouter.shared.enqueue(urls)
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        MacOpenFileRouter.shared.enqueue([URL(fileURLWithPath: filename)])
        return true
    }
}

/// 打开请求缓冲：App 冷启动时 openFiles 会早于 SwiftUI 页面出现，
/// 先存下来，等根视图出现（或已经出现收到通知）再取走。
final class MacOpenFileRouter {
    static let shared = MacOpenFileRouter()

    private var pending: [URL] = []
    private var recentPaths: [String: Date] = [:]

    func enqueue(_ urls: [URL]) {
        var added = false
        let now = Date()
        for url in urls {
            guard MacLibraryView.isSupportedMediaFile(url) else { continue }
            let path = url.standardizedFileURL.path
            if pending.contains(where: { $0.standardizedFileURL.path == path }) { continue }
            // 老式 openFiles 与新式 open 回调偶尔会同时到达，1 秒内同一路径只开一次
            if let seen = recentPaths[path], now.timeIntervalSince(seen) < 1 { continue }
            recentPaths[path] = now
            pending.append(url)
            added = true
        }
        guard added else { return }
        NotificationCenter.default.post(name: .macOpenMediaURLs, object: nil)
    }

    func takePending() -> [URL] {
        defer { pending.removeAll() }
        return pending
    }
}
