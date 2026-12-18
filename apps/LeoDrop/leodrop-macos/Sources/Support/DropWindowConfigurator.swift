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
/// `hiddenTitleBar` 下窗口圆角完全由系统给，macOS 26 的默认半径偏大，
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

/// 把窗口左上角红黄绿三颗系统按钮往面板内部挪。
///
/// `hiddenTitleBar` 下 AppKit 默认把它们放在窗口边缘，正好压在侧栏圆角
/// 边框上。这里保留系统按钮，只调整它们在标题栏里的原点，并监听窗口
/// 尺寸变化，避免调整窗口后被系统重新排回原位。
struct DropTrafficLightInset: NSViewRepresentable {
    var horizontal: CGFloat = 14
    var vertical: CGFloat = 14

    func makeNSView(context: Context) -> NSView {
        TrafficLightInsetView(horizontal: horizontal, vertical: vertical)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class TrafficLightInsetView: NSView {
    private let horizontal: CGFloat
    private let vertical: CGFloat
    private var baseFrames: [NSWindow.ButtonType: CGRect] = [:]
    private var observer: NSObjectProtocol?

    init(horizontal: CGFloat, vertical: CGFloat) {
        self.horizontal = horizontal
        self.vertical = vertical
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }

        captureBaseFrames(in: window)
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.apply()
        }
        apply()
    }

    override func layout() {
        super.layout()
        apply()
    }

    private func captureBaseFrames(in window: NSWindow) {
        for type in Self.buttonTypes {
            guard let button = window.standardWindowButton(type) else { continue }
            baseFrames[type] = button.frame
        }
    }

    private func apply() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }

        for type in Self.buttonTypes {
            guard let button = window.standardWindowButton(type),
                  let base = baseFrames[type] else { continue }

            var frame = button.frame
            frame.origin.x = base.origin.x + horizontal
            // AppKit 标题栏坐标原点在左下角，向下挪要减 y。
            frame.origin.y = base.origin.y - vertical
            button.frame = frame
        }
    }

    private static let buttonTypes: [NSWindow.ButtonType] = [
        .closeButton,
        .miniaturizeButton,
        .zoomButton
    ]
}
