import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

/// 结果页主色按钮
struct MacMaskAccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(MacTheme.accent.opacity(configuration.isPressed ? 0.8 : 1))
            )
            .contentShape(Rectangle())
    }
}

// MARK: - 结果预览（播放 + 可拖动进度条）
