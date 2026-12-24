#if os(macOS)
import SwiftUI

/// 只设置主窗口外观，保留系统窗口按钮行为。
public struct MacMainWindowChrome: NSViewRepresentable {
    private let backgroundColor: NSColor
    private let customize: (NSWindow) -> Void

    public init(backgroundColor: NSColor, customize: @escaping (NSWindow) -> Void = { _ in }) {
        self.backgroundColor = backgroundColor
        self.customize = customize
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            apply(to: window)
            customize(window)
        }
        return view
    }

    public func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = view.window { apply(to: window) }
        }
    }

    private func apply(to window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.backgroundColor = backgroundColor
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }
}
#endif
