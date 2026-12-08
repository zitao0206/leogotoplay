import AppKit
import AVFoundation
import SwiftUI
import LeogotoPlayCore

extension MacCutView {
    // MARK: - 高级工具

    var hotTools: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(T("高级工具"))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                // V6.9：原火苗图标换成订阅入口；已订阅只留图标，不再推销
                if subscription.isUnlocked {
                    Image(systemName: "crown.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(MacTheme.accent.opacity(0.92))
                } else {
                    Button {
                        openSubscription()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(T("订阅解锁"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(MacTheme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(MacTheme.accent.opacity(0.18), in: Capsule())
                        .overlay(Capsule().strokeBorder(MacTheme.accent.opacity(0.35), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help(T("订阅解锁全部高级工具"))
                }
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: tools.count),
                spacing: 10
            ) {
                ForEach(tools, id: \.title) { tool in
                    MacToolTile(icon: tool.icon, title: tool.title) {
                        switch tool.kind {
                        case .faceExtract:
                            MacFaceExtractWindowManager.shared.open()
                        case .faceMask:
                            MacFaceMaskWindowManager.shared.open(library: library)
                        case .textExtract:
                            MacTextExtractWindowManager.shared.open()
                        case .split:
                            MacVideoSplitWindowManager.shared.open(library: library)
                        case .batchCompress:
                            MacBatchCompressWindowManager.shared.open()
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if tool.kind == .batchCompress {
                            Text(T("NEW"))
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(MacTheme.accent, in: Capsule())
                                .offset(x: -6, y: 6)
                        }
                    }
                }
            }
        }
        .padding(18)
        // 高级工具卡片：底部再多留 10pt，让四颗按钮离卡片下沿松一点
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(MacTheme.inkGradient)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [MacTheme.accent.opacity(0.30), .clear],
                            center: .topTrailing,
                            startRadius: 4,
                            endRadius: 320
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(MacTheme.inkStroke, lineWidth: 1)
        )
    }
}
