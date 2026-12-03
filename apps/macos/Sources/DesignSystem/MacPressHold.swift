import AppKit
import SwiftUI
import LeogotoPlayCore

struct MacPressHoldOverlay: NSViewRepresentable {
    var onTap: () -> Void
    var onLongPress: () -> Void
    var onSecondary: () -> Void
    var onHoverChange: ((Bool) -> Void)? = nil

    func makeNSView(context: Context) -> MacPressHoldView {
        let view = MacPressHoldView()
        view.onTap = onTap
        view.onLongPress = onLongPress
        view.onSecondary = onSecondary
        view.onHoverChange = onHoverChange
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacPressHoldView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func updateNSView(_ view: MacPressHoldView, context: Context) {
        view.onTap = onTap
        view.onLongPress = onLongPress
        view.onSecondary = onSecondary
        view.onHoverChange = onHoverChange
    }
}

final class MacPressHoldView: NSView {
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    var onSecondary: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?

    private var pending: DispatchWorkItem?
    private var didLongPress = false
    private var downPoint = NSPoint.zero

    override var isFlipped: Bool { true }
    private var hovering = false

    override func mouseDown(with event: NSEvent) {
        didLongPress = false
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
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x - downPoint.x, point.y - downPoint.y) > 8 {
            pending?.cancel()
            pending = nil
        }
    }

    override func mouseUp(with event: NSEvent) {
        pending?.cancel()
        pending = nil
        if !didLongPress { onTap?() }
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
