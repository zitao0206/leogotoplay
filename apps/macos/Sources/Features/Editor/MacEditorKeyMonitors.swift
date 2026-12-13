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

// MARK: - 时间轴方向键监听

/// 剪辑窗口里用方向键操作刻度指针：
/// ← / → 按 0.1 秒步长后退 / 前进；↑ 回到起点；↓ 跳到末端。
struct EditorArrowKeyMonitor: ViewModifier {
    let onSeek: (Double) -> Void
    let onJumpStart: () -> Void
    let onJumpEnd: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard let window = event.window ?? NSApp.keyWindow,
                          window.identifier?.rawValue == MacEditorWindowManager.windowIdentifier,
                          window.attachedSheet == nil else { return event }
                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    if flags.contains(.command) || flags.contains(.option) || flags.contains(.control) {
                        return event
                    }
                    if window.firstResponder is NSTextView { return event }
                    switch event.keyCode {
                    case 123: // ←
                        onSeek(-0.1)
                        return nil
                    case 124: // →
                        onSeek(0.1)
                        return nil
                    case 126: // ↑
                        onJumpStart()
                        return nil
                    case 125: // ↓
                        onJumpEnd()
                        return nil
                    default:
                        return event
                    }
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

// MARK: - 点空白取消选中

/// 鼠标当前是否停在「可选中对象」（素材 cell / 时间轴片段）上。
/// 用引用类型而不是 @State 布尔值，保证 NSEvent 闭包里读到的是最新值。
final class EditorPointerTracker {
    var isOverSelectableItem = false
    /// 鼠标是否停在依赖选中态的控件上（工具条、素材区“删除”按钮等）。
    /// 这些控件按下鼠标时不能先清选中，否则按钮动作执行时已经找不到选中对象。
    var isOverProtectedControl = false
}

/// 剪辑窗口里按下鼠标时：如果落点不是素材 cell、也不是时间轴片段，
/// 立即清空素材与片段的选中态。这样点播放器、素材区空白、时间轴空白、
/// 工具条等任何非选中区域，都会把旧选中取消掉。
struct EditorClickAwayMonitor: ViewModifier {
    let isOverSelectableItem: () -> Bool
    let isOverProtectedControl: () -> Bool
    let onClickAway: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                    guard let window = event.window,
                          window.identifier?.rawValue == MacEditorWindowManager.windowIdentifier,
                          window.attachedSheet == nil else { return event }
                    // 标题栏 / 窗口按钮不属于编辑区，不参与取消选中
                    if let contentView = window.contentView {
                        let point = contentView.convert(event.locationInWindow, from: nil)
                        guard contentView.bounds.contains(point) else { return event }
                    }
                    if !isOverSelectableItem(), !isOverProtectedControl() {
                        onClickAway()
                    }
                    return event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}
