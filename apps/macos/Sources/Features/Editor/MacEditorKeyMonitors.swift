import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

// MARK: - 播放器的空格键监听

/// V2.8.0：剪辑窗口里按空格切换播放 / 暂停。文字输入框聚焦时原样放行，
/// ⌘ / ⌥ 组合键（系统快捷键，如 ⌘Space）不拦；其余情况吞掉空格，避免顺带触发聚焦按钮。
struct SpaceKeyMonitor: ViewModifier {
    let onSpace: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard let window = event.window,
                          window.identifier?.rawValue == MacEditorWindowManager.windowIdentifier,
                          window.attachedSheet == nil else { return event }
                    guard event.keyCode == 49 else { return event }
                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    if flags.contains(.command) || flags.contains(.option) || flags.contains(.control) { return event }
                    if window.firstResponder is NSTextView { return event }
                    onSpace()
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

// MARK: - 素材列表的 Delete 键监听

/// 剪辑窗口里按 Delete / 前向 Delete 删掉选中的素材（不吞主窗口和其他文字输入的键）
struct DeleteKeyMonitor: ViewModifier {
    let onDelete: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard let window = event.window,
                          window.identifier?.rawValue == MacEditorWindowManager.windowIdentifier,
                          window.attachedSheet == nil else { return event }
                    guard event.keyCode == 51 || event.keyCode == 117 else { return event }
                    if window.firstResponder is NSTextView { return event }
                    onDelete()
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}
