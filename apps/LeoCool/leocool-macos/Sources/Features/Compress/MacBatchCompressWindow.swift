import AppKit
import SwiftUI

/// 批量压缩的独立窗口管理器（照 MacVideoSplitWindowManager 模板）。
/// 批量任务是长流程，独立窗口避免挡住主界面，关窗后状态自动释放。
@MainActor
final class MacBatchCompressWindowManager: NSObject, NSWindowDelegate {
    static let shared = MacBatchCompressWindowManager()

    private var window: NSWindow?

    func open() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        MacWindowTitles.set(window, key: "批量压缩")
        window.subtitle = "LeoCool"
        window.minSize = NSSize(width: 760, height: 560)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        window.center()
        window.delegate = self

        let root = MacBatchCompressView {
            [weak window] in window?.close()
        }
        .tint(MacTheme.accent)
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
