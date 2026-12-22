import SwiftUI
import AppKit

extension View {
    /// 点击弹框以外的父窗口区域时关闭当前 sheet。
    ///
    /// 嵌套 sheet 场景下，点击内层弹框不会误关外层：只有事件落在父主窗口才触发关闭。
    func dismissOnOutsideClick() -> some View {
        modifier(OutsideClickDismissModifier())
    }
}

private struct OutsideClickDismissModifier: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear { start() }
            .onDisappear { stop() }
    }

    private func start() {
        let parent = NSApp.mainWindow
        let mask = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            guard let clicked = event.window else { return event }
            if let parent, clicked === parent {
                DispatchQueue.main.async { dismiss() }
                return nil
            }
            return event
        }
        monitor = mask
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
