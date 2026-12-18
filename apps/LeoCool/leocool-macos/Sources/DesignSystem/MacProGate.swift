import AppKit
import SwiftUI
import LeogotoCoolKit

/// V6.9：macOS 端高级工具的统一付费墙。
///
/// 四个高级工具都能免费用到出结果，只有「保存 / 存入视频库 / 导出 / 复制」这些
/// 把结果拿走的动作需要订阅。未订阅时点这些按钮，统一弹这一个提示。
struct MacProGateModifier: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.alert(T("这是高级功能"), isPresented: $isPresented) {
            Button(T("去订阅")) { openSubscriptionFromProTool() }
            Button(T("取消"), role: .cancel) {}
        } message: {
            Text(T("订阅后即可保存、导出或复制结果，解锁全部高级工具。"))
        }
    }
}

extension View {
    /// 未订阅时点「保存 / 导出 / 复制」弹付费墙
    func proGateAlert(isPresented: Binding<Bool>) -> some View {
        modifier(MacProGateModifier(isPresented: isPresented))
    }
}

/// 判断一次需要订阅的动作要不要放行：未订阅就打开付费墙并返回 false。
/// 订阅总开关关闭时一律放行，避免付费墙后面的功能变成死路。
@MainActor
func requireSubscription(_ showAlert: Binding<Bool>) -> Bool {
    guard LeoCoolSubscription.isEnabled else { return true }
    if LeoCoolSubscription.shared.isUnlocked { return true }
    showAlert.wrappedValue = true
    return false
}

/// 从高级工具窗口跳订阅：把主窗口切到 Mine，并收掉工具窗口，别挡住订阅卡片。
@MainActor
func openSubscriptionFromProTool() {
    let toolWindow = NSApp.keyWindow
    UserDefaults.standard.set(MacSection.mine.rawValue, forKey: "tab.selected")
    NSApp.activate(ignoringOtherApps: true)
    // 主窗口 + 工具窗口同时在，说明当前这个是工具窗口
    if let toolWindow, NSApp.windows.filter({ $0.isVisible }).count > 1 {
        toolWindow.close()
    }
    NSApp.windows.first(where: { $0.isVisible })?.makeKeyAndOrderFront(nil)
}
