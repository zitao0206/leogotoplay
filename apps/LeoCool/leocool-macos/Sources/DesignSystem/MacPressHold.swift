import AppKit
import SwiftUI

struct MacPressHoldOverlay: NSViewRepresentable {
    var onTap: () -> Void
    var onLongPress: () -> Void
    var onSecondary: () -> Void
    var onHoverChange: ((Bool) -> Void)? = nil
    /// 带修饰键的单击：⌘ / ⇧ 用来做多选
    var onAdditiveTap: (() -> Void)? = nil

    func makeNSView(context: Context) -> MacPressHoldView {
        let view = MacPressHoldView()
        apply(to: view)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacPressHoldView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func updateNSView(_ view: MacPressHoldView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: MacPressHoldView) {
        view.onTap = onTap
        view.onLongPress = onLongPress
        view.onSecondary = onSecondary
        view.onHoverChange = onHoverChange
        view.onAdditiveTap = onAdditiveTap
    }
}

final class MacPressHoldView: NSView {
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    var onSecondary: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?
    var onAdditiveTap: (() -> Void)?

    private var pending: DispatchWorkItem?
    private var didLongPress = false
    private var didDrag = false
    private var downPoint = NSPoint.zero

    private var hovering = false

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
    }

    /// 登记/注销「这一层可以作为文件夹落点」

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        didLongPress = false
        didDrag = false
        downPoint = convert(event.locationInWindow, from: nil)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.didLongPress = true
            self.onLongPress?()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    override func mouseDragged(with event: NSEvent) {
        // 应用内视频不参与拖拽：拖出卡片只是普通鼠标位移，既不拖去文件夹，也不拖出到 Finder。
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - downPoint.x, point.y - downPoint.y) > 4 else { return }
        didDrag = true
        pending?.cancel()
        pending = nil
    }

    override func mouseUp(with event: NSEvent) {
        pending?.cancel()
        pending = nil
        guard !didLongPress, !didDrag else { return }
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift),
           let onAdditiveTap {
            onAdditiveTap()
        } else {
            onTap?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onSecondary?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        onHoverChange?(false)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
