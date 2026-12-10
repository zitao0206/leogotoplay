import AppKit
import SwiftUI
import LeogotoPlayCore

@main
struct LeogotoPlayMacApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var auth = AuthStore()
    @NSApplicationDelegateAdaptor(MacDocumentOpenDelegate.self) private var documentOpenDelegate

    init() {
        // V2.0：整个 App 走深色外观（黑底 + 暖红点缀），和 Cut 页的黑红主视觉一致
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)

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
                guard name.hasPrefix("mac-split-") || name.hasPrefix("mac-face-mask") else { continue }
                try? fm.removeItem(at: url)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .environmentObject(library)
                .environmentObject(auth)
                .tint(MacTheme.accent)
                .frame(minWidth: 980, minHeight: 640)
                .background(MacWindowChromeConfigurator())
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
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
        window.titleVisibility = .visible
    }
}

extension Notification.Name {
    static let macImportVideo = Notification.Name("leogotoplay.mac.importVideo")
    /// Finder「打开方式」送进来的音视频文件
    static let macOpenMediaURLs = Notification.Name("leogotoplay.mac.openMediaURLs")
}

/// 接收 Finder / LaunchServices 通过「打开方式」送来的文件。
/// 只负责排队，等 MacRootView 起来后统一交给播放器窗口。
final class MacDocumentOpenDelegate: NSObject, NSApplicationDelegate {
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
