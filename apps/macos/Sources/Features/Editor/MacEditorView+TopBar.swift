import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 顶栏

    /// 点空白处：素材选中态、时间轴片段选中态一起清掉
    func clearSelections() {
        if !selectedMaterialIDs.isEmpty {
            selectedMaterialIDs.removeAll()
        }
        if model.isClipSelected {
            model.isClipSelected = false
        }
    }

    var header: some View {
        HStack(spacing: 12) {
            // V3.0.0：项目名只在窗口标题栏显示，这行不再重复

            if !model.hasClips {
                Text(T("空白项目"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MacTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MacTheme.accent.opacity(0.14), in: Capsule())
            }

            if model.hasClips {
                Text("\(model.currentTime.timecode) / \(model.outputDuration.timecode)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if model.isLoading {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { clearSelections() }
    }
}
