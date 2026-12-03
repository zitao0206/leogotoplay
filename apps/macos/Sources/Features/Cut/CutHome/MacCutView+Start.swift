import AppKit
import AVFoundation
import SwiftUI
import LeogotoPlayCore

extension MacCutView {
    // MARK: - 添加 + 开始编辑

    var startEditCard: some View {
        Button {
            // 新开一个剪辑窗口（先空着，视频从窗口里的素材墙拖进编辑区载入）
            MacEditorWindowManager.shared.open(source: nil, library: library)
        } label: {
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(MacTheme.accent.opacity(0.18))
                    )
                Text(T("开始编辑"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 27)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(MacTheme.surface)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [MacTheme.accent.opacity(0.13), MacTheme.accent.opacity(0.03)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(MacTheme.accent.opacity(0.22), lineWidth: 1)
        )
    }
}
