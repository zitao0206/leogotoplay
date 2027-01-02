import AVFoundation
import AppKit
import SwiftUI
import LeogotoCoolKit

// MARK: - 播放窗口（V3.1.1）

/// 播放器独立开窗：黑底、画面按原比例自适应铺满、底部悬浮控制面板（对齐参考稿）。
@MainActor
extension Notification.Name {
    /// 播放窗口即将关闭（点左上角红叉时发出），播放页据此停播
    static let macPlayerWindowWillClose = Notification.Name("MacPlayerWindowWillClose")
}

/// 单播放窗口的换片请求：窗口不重建，播放页只切换 AVPlayerItem。
/// 这样音量、倍速、全屏和窗口位置都不会因为换视频被重置。
final class MacPlayerSession: ObservableObject {
    struct Request: Identifiable {
        let id = UUID()
        let item: VideoItem
        let playbackURL: URL?
    }

    @Published private(set) var request: Request

    init(item: VideoItem, playbackURL: URL?) {
        request = Request(item: item, playbackURL: playbackURL)
    }

    func load(item: VideoItem, playbackURL: URL?) {
        request = Request(item: item, playbackURL: playbackURL)
    }
}

@MainActor
final class MacPlayerWindowManager: NSObject, NSWindowDelegate {
    static let shared = MacPlayerWindowManager()
    /// 播放窗口标识：方向键监听只认这个窗口，避免影响剪辑页和首页。
    static let windowIdentifier = NSUserInterfaceItemIdentifier("leocool.mac.player")

    private struct Entry {
        let window: NSWindow
        let key: String
        let session: MacPlayerSession
        /// 外部文件通过 LaunchServices 打开时拿到的安全作用域，切换/关窗时归还
        let scopedURL: URL?
    }

    private var current: Entry?

    func open(item: VideoItem, library: LibraryStore) {
        present(item: item, key: "lib:\(item.id.uuidString)",
                playbackURL: nil, scopedURL: nil, library: library)
    }

    /// Finder「打开方式」：直接播放外部文件，不复制进 Library。
    /// 不持有文件副本，播放期间靠 sandbox 的安全作用域读取。
    func openExternal(url: URL, library: LibraryStore, reload: Bool = false) {
        let key = "file:\(url.standardizedFileURL.path)"
        // 再次拖入同一文件时重新起播，复用已取得的访问权限和兼容副本。
        if reload, let current, current.key == key {
            let request = current.session.request
            current.session.load(item: request.item, playbackURL: request.playbackURL)
            current.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let item = VideoItem(
            title: url.deletingPathExtension().lastPathComponent,
            fileName: url.lastPathComponent,
            fileSize: fileSize,
            source: .files
        )
        let scoped = url.startAccessingSecurityScopedResource() ? url : nil
        // HEVC `hev1` 直接播会报 -12906：复制一份规范化成 hvc1 再交给播放器，
        // 原文件不动；库里的视频导入时已经规范化过，这里只兜外部文件
        let playbackURL = HEVCSampleEntryNormalizer.normalizedCopy(of: url) ?? url
        present(item: item, key: key,
                playbackURL: playbackURL, scopedURL: scoped, library: library)
    }

    private func present(item: VideoItem, key: String, playbackURL: URL?,
                         scopedURL: URL?, library: LibraryStore) {
        if let current, current.key == key {
            scopedURL?.stopAccessingSecurityScopedResource()
            current.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        if let current {
            // 复用同一个窗口：播放页内部换片，不重建 NSWindow / 不重置音量与倍速。
            let previousScopedURL = current.scopedURL
            current.session.load(item: item, playbackURL: playbackURL)
            current.window.title = item.title
            current.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.current = Entry(window: current.window, key: key,
                                 session: current.session, scopedURL: scopedURL)
            // 等本次换片完成后再归还旧文件的安全作用域，避免旧播放器还在读盘。
            if let previousScopedURL {
                DispatchQueue.main.async {
                    previousScopedURL.stopAccessingSecurityScopedResource()
                }
            }
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 690),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.identifier = Self.windowIdentifier
        window.title = item.title
        // 标题由播放页自己画在最上方，窗口标题栏留空、透明
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        // 让窗口接收 mouseMoved，否则 hover / 面板显隐在独立窗口里收不到事件
        window.acceptsMouseMovedEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 880, height: 520)
        window.center()
        window.delegate = self

        let session = MacPlayerSession(item: item, playbackURL: playbackURL)
        let root = MacPlayerView(item: item, playbackURL: playbackURL, session: session)
            .environmentObject(library)

        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        current = Entry(window: window, key: key, session: session, scopedURL: scopedURL)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        // 关窗必须停播：窗口只是 orderOut，AVPlayer 还活着会在后台继续出声
        NotificationCenter.default.post(name: .macPlayerWindowWillClose, object: window)
        if let entry = current, entry.window === window {
            entry.scopedURL?.stopAccessingSecurityScopedResource()
            current = nil
        }
    }
}
