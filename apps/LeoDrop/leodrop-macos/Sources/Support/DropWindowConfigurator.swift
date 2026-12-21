import AppKit
import SwiftUI

/// 把一个 SwiftUI 窗口的底层 `NSWindow` 交出来，用来关掉系统窗口状态恢复。
///
/// 投递框是「随手用一下」的临时窗，不是主窗口。系统默认会在下次启动时把它
/// 恢复出来，表现为每次开机都弹一个空投递框——这跟「菜单栏弹层是主入口」
/// 的设计相冲，所以显式 `isRestorable = false`。
struct DropWindowConfigurator: NSViewRepresentable {
    var configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            configure(window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
