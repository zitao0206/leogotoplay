import AppKit
import SwiftUI
import LeogotoPlayCore

struct MacPressHoldOverlay: NSViewRepresentable {
    var onTap: () -> Void
    var onLongPress: () -> Void
    var onSecondary: () -> Void
    var onHoverChange: ((Bool) -> Void)? = nil
    /// 拖拽载荷（纯文本）：非空时，按住后拖出 4pt 就进入拖拽
    var dragPayload: (() -> String?)? = nil
    /// 拖到 Finder 时携带的原始文件（支持整组多选）
    var dragFileURLs: (() -> [URL])? = nil
    /// 跟着鼠标走的小徽标文案
    var dragBadgeText: String? = nil
    /// 带修饰键的单击：⌘ / ⇧ 用来做多选
    var onAdditiveTap: (() -> Void)? = nil
    /// 这一层兼作文件夹落点（落点 id）
    /// 有东西落在这一层：拿到拖拽载荷文本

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
        view.dragPayload = dragPayload
        view.dragFileURLs = dragFileURLs
        view.dragBadgeText = dragBadgeText
        view.onAdditiveTap = onAdditiveTap
    }
}

final class MacPressHoldView: NSView {
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    var onSecondary: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?
    var dragPayload: (() -> String?)?
    var dragFileURLs: (() -> [URL])?
    var dragBadgeText: String?
    var onAdditiveTap: (() -> Void)?

    private var pending: DispatchWorkItem?
    private var didLongPress = false
    private var downPoint = NSPoint.zero
    private var dragThreshold: CGFloat = 4

    /// 拖拽中
    private var isRegisteredAsTarget = false

    private var hovering = false

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
    }

    /// 登记/注销「这一层可以作为文件夹落点」

    // MARK: - 鼠标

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
        let distance = hypot(point.x - downPoint.x, point.y - downPoint.y)
        if distance > dragThreshold, let payload = dragPayload?(), !payload.isEmpty {
            pending?.cancel()
            pending = nil
            beginDrag(payload: payload, fileURLs: dragFileURLs?() ?? [])
            return
        }
        if distance > 8 {
            pending?.cancel()
            pending = nil
        }
    }

    override func mouseUp(with event: NSEvent) {
        pending?.cancel()
        pending = nil
        guard !didLongPress else { return }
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

    // MARK: - 拖拽

    private func beginDrag(payload: String, fileURLs: [URL]) {
        let image = badgeImage()
        var items: [NSDraggingItem] = []

        // 每个文件一个拖拽项，Finder 才会一次复制整组；
        // 第一项额外带上库内移动用的文本载荷，App 内拖到文件夹仍然走原来的移动逻辑。
        for (index, url) in fileURLs.enumerated() {
            let pasteboard = NSPasteboardItem()
            pasteboard.setString(url.absoluteString, forType: .fileURL)
            pasteboard.setString(payload, forType: LibraryDragPayload.pasteboardType)
            if index == 0 {
                pasteboard.setString(payload, forType: .string)
            }
            items.append(NSDraggingItem(pasteboardWriter: pasteboard))
        }
        if items.isEmpty {
            items = [NSDraggingItem(pasteboardWriter: payload as NSString)]
        }

        let origin = convert(downPoint, to: nil)
        for (index, item) in items.enumerated() {
            let offset = CGFloat(index) * 6
            let frame = NSRect(x: origin.x + 8 + offset,
                               y: origin.y - image.size.height / 2 + offset,
                               width: image.size.width,
                               height: image.size.height)
            item.setDraggingFrame(convert(frame, from: nil), contents: image)
        }

        let session = beginDraggingSession(with: items, event: NSApp.currentEvent ?? NSEvent(),
                                           source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    private func badgeImage() -> NSImage {
        let text = (dragBadgeText?.isEmpty == false ? dragBadgeText! : "1")
        let height: CGFloat = 34
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        let width = min(max(textWidth + 26, 60), 220)
        let image = NSImage(size: CGSize(width: width, height: height))
        image.lockFocus()
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        NSColor(calibratedWhite: 0.12, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
        NSColor(calibratedWhite: 1, alpha: 0.14).setStroke()
        NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8).stroke()
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let textSize = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(at: CGPoint(x: (width - textSize.width) / 2,
                                            y: (height - textSize.height) / 2),
                                withAttributes: attrs)
        image.unlockFocus()
        return image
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

extension MacPressHoldView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // App 内拖到文件夹是移动；拖到 Finder 是复制，绝不把库里的原文件搬走。
        context == .withinApplication ? .move : .copy
    }
}
