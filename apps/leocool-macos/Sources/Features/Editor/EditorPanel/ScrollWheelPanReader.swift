import AppKit
import CoreGraphics
import SwiftUI

struct ScrollWheelPanReader: NSViewRepresentable {
    let onPan: (CGFloat) -> Void

    func makeNSView(context: Context) -> NSView {
        PanCatcher(onPan: onPan)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? PanCatcher)?.onPan = onPan
    }

    final class PanCatcher: NSView {
        var onPan: (CGFloat) -> Void
        var monitor: Any?

        init(onPan: @escaping (CGFloat) -> Void) {
            self.onPan = onPan
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, let window = self.window, event.window === window else { return event }
                    let point = self.convert(event.locationInWindow, from: nil)
                    guard self.bounds.contains(point) else { return event }

                    var delta = event.scrollingDeltaX
                    if abs(delta) < 0.5, event.modifierFlags.contains(.shift) {
                        delta = event.scrollingDeltaY
                    }
                    guard abs(delta) > 0.5 else { return event }
                    self.onPan(delta)
                    return nil
                }
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}


// MARK: - 时间轴拖放（V2.8.6：素材拖进来上轨道，片段拖动能换顺序）

/// 读拖放载荷并把落点 x 交给上层：素材按顺序追加，片段按 x 算插入位置
