import AppKit
import SwiftUI

/// The review and editor share the same three full-width actions.
struct CardActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var tint: Color = .secondary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(tint.opacity(configuration.isPressed ? 0.22 : 0.12),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
    }
}

extension View {
    func memoResizableSheet(minimum: NSSize,
                            defaultSize: NSSize? = nil,
                            matchParentHeight: Bool = false,
                            matchReviewWindow: Bool = false) -> some View {
        background(SheetWindowSettings(minimum: minimum,
                                       defaultSize: defaultSize,
                                       matchParentHeight: matchParentHeight,
                                       matchReviewWindow: matchReviewWindow))
    }

    func memoResizeGrips(minimum: NSSize, onBegin: (() -> Void)? = nil) -> some View {
        overlay {
            VStack(spacing: 0) {
                HStack {
                    ResizeGrip(corner: .topLeft, minimum: minimum, onBegin: onBegin)
                    Spacer()
                    ResizeGrip(corner: .topRight, minimum: minimum, onBegin: onBegin)
                }
                Spacer()
                HStack {
                    ResizeGrip(corner: .bottomLeft, minimum: minimum, onBegin: onBegin)
                    Spacer()
                    ResizeGrip(corner: .bottomRight, minimum: minimum, onBegin: onBegin)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }
}

/// A notebook can present an editor of its own. Configure only this view's sheet.
private struct SheetWindowSettings: NSViewRepresentable {
    let minimum: NSSize
    let defaultSize: NSSize?
    let matchParentHeight: Bool
    let matchReviewWindow: Bool

    func makeNSView(context: Context) -> SettingsView {
        let view = SettingsView()
        view.minimum = minimum
        view.defaultSize = defaultSize
        view.matchParentHeight = matchParentHeight
        view.matchReviewWindow = matchReviewWindow
        return view
    }

    func updateNSView(_ view: SettingsView, context: Context) {
        view.applyWindowSettings()
    }

    final class SettingsView: NSView {
        var minimum: NSSize = .zero
        var defaultSize: NSSize?
        var matchParentHeight = false
        var matchReviewWindow = false
        private var didApply = false
        private var retryCount = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyWindowSettings()
        }

        func applyWindowSettings() {
            guard !didApply else { return }
            guard let attachedWindow = window, Self.isRealSheetWindow(attachedWindow) else {
                retryCount += 1
                if retryCount < 20 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        self?.applyWindowSettings()
                    }
                }
                return
            }
            let window = attachedWindow
            didApply = true
            window.isRestorable = false
            window.styleMask.insert(.resizable)
            window.isMovableByWindowBackground = true
            window.contentMinSize = minimum
            // A sheet with its own SwiftUI ideal size must never be resized after presentation.
            guard defaultSize != nil || matchParentHeight || matchReviewWindow else { return }
            var size = defaultSize ?? window.contentView?.bounds.size ?? minimum
            if matchParentHeight {
                let parent = topLevelWindow(window)
                size.height = parent?.contentView?.bounds.height ?? parent?.frame.height ?? size.height
            }
            if matchReviewWindow {
                let sidebarWidth: CGFloat = 208
                let rootWindow = NSApp.mainWindow ?? topLevelWindow(window)
                guard let rootFrame = rootWindow?.frame else { return }
                size.width = max(minimum.width, rootFrame.width - sidebarWidth)
                size.height = 700
                window.setContentSize(size)
                var frame = window.frame
                frame.origin.x = rootFrame.minX + sidebarWidth
                frame.origin.y = rootFrame.minY
                window.setFrame(frame, display: false)
                window.isMovableByWindowBackground = true
                return
            }
            window.setContentSize(size)
            window.isMovableByWindowBackground = true
        }

        private func topLevelWindow(_ window: NSWindow) -> NSWindow? {
            var current: NSWindow? = window
            while let parent = current?.sheetParent {
                current = parent
            }
            return current ?? NSApp.mainWindow
        }

        private static func isRealSheetWindow(_ window: NSWindow) -> Bool {
            window.isSheet && window.isVisible && window.alphaValue > 0 && !window.isMiniaturized &&
            window.frame.width > 510 && window.frame.height > 300
        }

    }
}

private struct ResizeGrip: View {
    enum Corner { case topLeft, topRight, bottomLeft, bottomRight }

    let corner: Corner
    let minimum: NSSize
    let onBegin: (() -> Void)?

    var body: some View {
        Handle(corner: corner, minimum: minimum, onBegin: onBegin)
            .frame(width: 26, height: 26)
            .help(T("调整窗口大小"))
    }

    private struct Handle: NSViewRepresentable {
        let corner: Corner
        let minimum: NSSize
        let onBegin: (() -> Void)?

        func makeNSView(context: Context) -> Grip { Grip() }

        func updateNSView(_ view: Grip, context: Context) {
            view.onBegin = onBegin
            view.corner = corner
            view.minimum = minimum
        }
    }

    private final class Grip: NSView {
        var corner: Corner = .bottomRight
        var minimum: NSSize = .zero
        var onBegin: (() -> Void)?
        private var dragStart: (point: NSPoint, frame: NSRect)?

        override func draw(_ dirtyRect: NSRect) {
            NSColor.tertiaryLabelColor.setStroke()
            let lines = NSBezierPath()
            lines.lineWidth = 1.5
            lines.lineCapStyle = .round
            let mx = bounds.maxX
            let my = bounds.maxY
            for offset in [5.0, 9.0, 13.0] {
                switch corner {
                case .bottomRight:
                    lines.move(to: NSPoint(x: mx - 7 - offset, y: 7))
                    lines.line(to: NSPoint(x: mx - 7, y: 7 + offset))
                case .bottomLeft:
                    lines.move(to: NSPoint(x: 7 + offset, y: 7))
                    lines.line(to: NSPoint(x: 7, y: 7 + offset))
                case .topRight:
                    lines.move(to: NSPoint(x: mx - 7 - offset, y: my - 7))
                    lines.line(to: NSPoint(x: mx - 7, y: my - 7 - offset))
                case .topLeft:
                    lines.move(to: NSPoint(x: 7 + offset, y: my - 7))
                    lines.line(to: NSPoint(x: 7, y: my - 7 - offset))
                }
            }
            lines.stroke()
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            onBegin?()
            dragStart = (window.convertPoint(toScreen: event.locationInWindow), window.frame)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let (point, frame) = dragStart, let window else { return }
            let mouse = window.convertPoint(toScreen: event.locationInWindow)
            let left = corner == .topLeft || corner == .bottomLeft
            let top = corner == .topLeft || corner == .topRight
            let dx = left ? point.x - mouse.x : mouse.x - point.x
            let dy = top ? mouse.y - point.y : point.y - mouse.y
            let screen = window.screen?.visibleFrame ?? frame
            let minFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: minimum)).size

            // AppKit keeps an attached sheet centered and pins its top edge.
            let attached = window.isSheet
            let maxWidth = attached ? 2 * min(frame.midX - screen.minX, screen.maxX - frame.midX)
                : (left ? frame.maxX - screen.minX : screen.maxX - frame.minX)
            let maxHeight = top && !attached ? screen.maxY - frame.minY : frame.maxY - screen.minY
            let width = max(minFrame.width, min(maxWidth, frame.width + dx * (attached ? 2 : 1)))
            let height = max(minFrame.height, min(maxHeight, frame.height + dy))
            let x = attached ? frame.midX - width / 2 : (left ? frame.maxX - width : frame.minX)
            let y = top && !attached ? frame.minY : frame.maxY - height
            window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }

        override func mouseUp(with event: NSEvent) { dragStart = nil }
    }
}
