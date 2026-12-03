import AVFoundation
import AppKit
import SwiftUI
import LeogotoPlayCore

struct MacPlayerClickCatcher: NSViewRepresentable {
    var onSingleClick: () -> Void
    var onDoubleClick: () -> Void

    func makeNSView(context: Context) -> MacPlayerClickView {
        let view = MacPlayerClickView()
        view.onSingleClick = onSingleClick
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: MacPlayerClickView, context: Context) {
        nsView.onSingleClick = onSingleClick
        nsView.onDoubleClick = onDoubleClick
    }
}

final class MacPlayerClickView: NSView {
    var onSingleClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var pendingSingle: DispatchWorkItem?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            pendingSingle?.cancel()
            pendingSingle = nil
            onDoubleClick?()
        } else {
            pendingSingle?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.onSingleClick?() }
            pendingSingle = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }
}

// MARK: - 拿窗口引用（置顶用）
