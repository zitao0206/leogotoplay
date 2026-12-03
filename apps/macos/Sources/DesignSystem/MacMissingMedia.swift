import AppKit
import SwiftUI
import LeogotoPlayCore

/// 「媒体丢失」占位：素材记的是原文件路径（不复制），原文件被移走 / 删掉时，
/// 最近编辑卡片、素材格、预览区、时间轴这四处用同一块暗红底 + 同一句文案，口径一致。
struct MacMissingMedia: View {
    enum Size {
        /// 素材格 / 时间轴片段：只放一行小字
        case compact
        /// 最近编辑卡片
        case card
        /// 预览区：大字 + 一句原因
        case canvas
    }

    var size: Size = .compact

    private var titleSize: CGFloat {
        switch size {
        case .compact: return 9
        case .card: return 10
        case .canvas: return 15
        }
    }

    private var hintSize: CGFloat {
        switch size {
        case .compact: return 8
        case .card: return 8.5
        case .canvas: return 11
        }
    }

    private var showsHint: Bool { size != .compact }

    var body: some View {
        ZStack {
            // 剪映同款暗红：上浅下深一点点，纯平会显得像渲染失败
            LinearGradient(
                colors: [
                    Color(red: 0.26, green: 0.06, blue: 0.06),
                    Color(red: 0.14, green: 0.02, blue: 0.02)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: showsHint ? 3 : 0) {
                Text(T("媒体丢失"))
                    .font(.system(size: titleSize, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if showsHint {
                    Text(T("原文件已被移动或删除"))
                        .font(.system(size: hintSize))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 3)
            .multilineTextAlignment(.center)
        }
    }
}
