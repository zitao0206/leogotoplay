import AVFoundation
import AppKit
import SwiftUI
import LeogotoPlayCore

extension MacPlayerView {
    // MARK: - 顶部标题 + 置顶钉子

    var titleBar: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            Text(current.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.leading, 90)
        .padding(.trailing, 56)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .overlay(alignment: .trailing) {
            // 钉子单独放在整窗顶部（见 pinButton），这里只留标题文字
            Color.clear.frame(width: 0, height: 0)
        }
        .background(
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        )
    }

    /// 右上角「在最前」钉子：贴窗口顶部 28pt 的标题条，垂直居中，上下留白一致
    var pinButton: some View {
        HStack(spacing: 6) {
            if pinHovering && pinVisible {
                Text(isPinned ? T("取消最前") : T("在最前"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.65), in: Capsule())
                    .fixedSize()
                    .transition(.opacity)
            }

            Button {
                isPinned.toggle()
                window?.level = isPinned ? .floating : .normal
            } label: {
                Image(systemName: "pin")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(pinHovering || isPinned ? MacTheme.accent : Color.white.opacity(0.85))
                    .rotationEffect(.degrees(isPinned ? 0 : 90))
                    .animation(.easeInOut(duration: 0.28), value: isPinned)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 28)
        .padding(.top, 7)
        .padding(.trailing, 10)
        .opacity(pinVisible ? 1 : 0)
        .allowsHitTesting(pinVisible)
        .animation(.easeInOut(duration: 0.2), value: pinVisible)
        .animation(.easeInOut(duration: 0.15), value: pinHovering)
    }
}
