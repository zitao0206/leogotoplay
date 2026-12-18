import SwiftUI
import UIKit
import LeogotoCoolKit

/// V6.9：高级工具的统一付费墙。
///
/// 四个高级工具（提取人脸 / 人脸打码 / 分割视频 / 提取文字）本身可以免费跑完，
/// 只有「保存到相册」「导出」「复制全部文字」这类拿结果的动作需要订阅。
/// 未订阅时点这些按钮，统一弹这一个提示，并把用户送到 Me 的订阅卡片。
struct ProGateModifier: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.alert(L("这是高级功能"), isPresented: $isPresented) {
            Button(L("去订阅")) {
                // 先把当前工具页收起来，再切到 Me
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    switchTab(to: .mine)
                }
            }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("订阅后即可保存、导出或复制结果，解锁全部高级工具。"))
        }
    }
}

extension View {
    /// 未订阅时点「保存 / 导出 / 复制」弹付费墙
    func proGateAlert(isPresented: Binding<Bool>) -> some View {
        modifier(ProGateModifier(isPresented: isPresented))
    }
}

/// 判断一次需要订阅的动作要不要放行：未订阅就打开付费墙并返回 false。
/// 订阅总开关关闭时一律放行，避免付费墙后面的功能变成死路。
@MainActor
func requireSubscription(_ showAlert: Binding<Bool>) -> Bool {
    guard LeoCoolSubscription.isEnabled else { return true }
    if LeoCoolSubscription.shared.isActive { return true }
    showAlert.wrappedValue = true
    return false
}
