import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

// MARK: - 导出进度弹框（V2.8.0）

enum MacExportPaths {
    /// 默认导出目录：用户「下载」文件夹
    static var downloads: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    }
}

struct MacExportSheet: View {
    @ObservedObject var model: MacEditorModel
    let errorText: String?
    /// 这次真正要写进去的目录（配置页可能改过，别再写死「下载」）
    var directory: URL = MacExportPaths.downloads
    var onSkipClip: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    let onClose: () -> Void

    private var progress: Double { min(max(model.exportProgress, 0), 1) }
    private var isDone: Bool { model.exportedURL != nil && !model.isExporting }

    private var title: String {
        if isDone { return T("导出完成") }
        if errorText != nil { return T("导出失败") }
        return T("正在导出")
    }

    private var titleIcon: String {
        if isDone { return "checkmark.circle.fill" }
        if errorText != nil { return "exclamationmark.triangle.fill" }
        return "arrow.up.circle.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: titleIcon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text(T("导出至：{1}", directory.path))
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)

            if model.isExporting {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(MacTheme.accent)
                HStack {
                    Text(model.exportStatusText ?? T("正在渲染时间轴…"))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                }
            }

            if let url = model.exportedURL, !model.isExporting {
                VStack(alignment: .leading, spacing: 4) {
                    Text(url.lastPathComponent)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(url.path)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }

            if let companion = model.exportedCompanionURL, !model.isExporting {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "music.note")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(companion.lastPathComponent)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    Text(companion.path)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }

            if let notice = model.exportNotice, !model.isExporting {
                Text(notice)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(hex: 0xFFC15A))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let errorText {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(hex: 0xFF7A63))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                if !model.isExporting,
                   let failure = model.pendingExportFailure,
                   failure.clipID != nil,
                   let onSkipClip {
                    Button {
                        onSkipClip()
                    } label: {
                        Text(T("跳过该片段并导出"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color(hex: 0xFF7A63), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if isDone, let url = model.exportedURL {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url, model.exportedCompanionURL].compactMap { $0 })
                    } label: {
                        Text(T("在访达中显示"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.12), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    // 导出中这个按钮就是「取消导出」：关弹框不取消任务，用户会以为还在后台偷偷跑
                    if model.isExporting, let onCancel {
                        onCancel()
                    } else {
                        onClose()
                    }
                } label: {
                    Text(model.isExporting ? T("取消导出") : (isDone ? T("完成") : T("关闭")))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background(MacTheme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .frame(width: 520)
        .background(MacTheme.surface)
    }
}
