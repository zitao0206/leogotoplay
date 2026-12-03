import AVFoundation
import AppKit
import SwiftUI
import LeogotoPlayCore

// MARK: - 播放窗口（V3.1.1）

/// 播放器独立开窗：黑底、画面按原比例自适应铺满、底部悬浮控制面板（对齐参考稿）。
@MainActor
extension Notification.Name {
    /// 播放窗口即将关闭（点左上角红叉时发出），播放页据此停播
    static let macPlayerWindowWillClose = Notification.Name("MacPlayerWindowWillClose")
}

final class MacPlayerWindowManager: NSObject, NSWindowDelegate {
    static let shared = MacPlayerWindowManager()

    private struct Entry {
        let window: NSWindow
        let videoID: UUID
    }

    private var entries: [Entry] = []

    func open(item: VideoItem, library: LibraryStore) {
        if let existing = entries.first(where: { $0.videoID == item.id }) {
            existing.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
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

        let root = MacPlayerView(item: item)
            .environmentObject(library)

        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        entries.append(Entry(window: window, videoID: item.id))
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        // 关窗必须停播：窗口只是 orderOut，AVPlayer 还活着会在后台继续出声
        NotificationCenter.default.post(name: .macPlayerWindowWillClose, object: window)
        entries.removeAll { $0.window === window }
    }
}
