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

/// 收敛窗口圆角。
///
/// 窗口圆角由系统给，macOS 26 的默认半径偏大，
/// 和侧栏自己的 22pt 圆角叠在一起显得过圆。这里把窗口圆角统一压到 12pt，
/// 并跟随窗口尺寸变化重新套用，避免系统在 resize 后重置回默认值。
enum DropWindowCorners {
    static let radius: CGFloat = 12

    static func apply(to window: NSWindow, radius: CGFloat = DropWindowCorners.radius) {
        guard let frame = window.contentView?.superview else { return }
        frame.wantsLayer = true
        frame.layer?.cornerRadius = radius
        frame.layer?.cornerCurve = .continuous
        frame.layer?.masksToBounds = true
        window.invalidateShadow()
    }
}
