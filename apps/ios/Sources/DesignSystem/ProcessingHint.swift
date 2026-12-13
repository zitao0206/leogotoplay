import SwiftUI

/// 进度页统一的两行提示：第一行「正在做什么」，第二行固定提示别锁屏/切后台。
/// 之前是一行拼成「正在…，请不要锁屏或切换程序」，字号小的时候会挤成一大段，
/// 拆成两行后更容易一眼看清。
struct ProcessingHint: View {
    let phase: String
    /// 正在收尾的提示（例如导出取消中）不需要再加「请不要锁屏」，传 false 去掉第二行
    var showsKeepAwake: Bool = true

    var body: some View {
        VStack(spacing: 4) {
            Text(phase)
            if showsKeepAwake {
                Text(L("请不要锁屏或切换程序"))
            }
        }
        .font(.system(size: 15))
        .foregroundStyle(.white.opacity(0.42))
        .multilineTextAlignment(.center)
    }
}