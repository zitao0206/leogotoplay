import AppKit
import AVFoundation
import LeogotoPlayCore
import SwiftUI

extension MacVideoSplitView {
    // MARK: 结果页

    func resultScreen(_ result: MacSplitResult) -> some View {
        VStack(spacing: 0) {
            header(
                title: T("分割结果"),
                trailing: AnyView(
                    HStack(spacing: 10) {
                        Button(T("导出到 Library")) {
                            // V6.9：存入视频库是高级功能，未订阅先引导订阅
                            guard requireSubscription($showProAlert) else { return }
                            saveToLibrary(result)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSaving)
                        Button(T("导出到文件夹")) {
                            // V6.9：导出到文件夹同样是高级功能
                            guard requireSubscription($showProAlert) else { return }
                            exportToFolder(result)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSaving)
                        Button(T("关闭")) { closeWindow() }
                            .buttonStyle(.bordered)
                    }
                )
            )

            HStack(spacing: 10) {
                infoChip(icon: "square.split.2x1", text: T("共 {1} 段", result.parts.count))
                infoChip(icon: "clock", text: T("原片 {1}", result.totalDuration.timecode))
                infoChip(icon: "clock.badge.checkmark", text: T("每段约 {1}", partDurationText))
                infoChip(icon: "internaldrive", text: T("共 {1}", totalSizeText))
                Spacer()
                Button(T("重新分割")) {
                    MacVideoSplitter.cleanUp(self.result)
                    self.result = nil
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.6))
            }
            .padding(.horizontal, MacTheme.pagePadding)
            .padding(.vertical, 10)

            if isSaving {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(MacTheme.accent)
                    Text(phaseText)
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.55))
                    Spacer()
                }
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.bottom, 6)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(result.parts) { part in
                        partRow(part)
                    }
                }
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.bottom, 20)
            }
        }
    }

    /// 几段加起来的总大小，用来和原片对一眼
    var totalSizeText: String {
        (result?.parts.reduce(Int64(0)) { $0 + $1.fileSize } ?? 0).fileSizeText
    }

    func infoChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2.weight(.semibold))
            Text(text).font(.caption2)
        }
        .foregroundStyle(Color.white.opacity(0.6))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.07), in: Capsule())
    }

    func partRow(_ part: MacSplitPart) -> some View {
        HStack(spacing: 12) {
            Text("\(part.index)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(MacTheme.accent)
                .frame(width: 26, height: 26)
                .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(T("第 {1} 段", part.index))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                Text("\(part.timeLabel) · \(part.duration.shortDuration) · \(part.fileSize.fileSizeText)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.45))
            }

            Spacer()

            Button {
                preview(part)
            } label: {
                Image(systemName: "play.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.white.opacity(0.65))
            }
            .buttonStyle(.plain)
            .help(T("预览这一段"))
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    var previewOverlay: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture { closePreview() }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(T("第 {1} 段预览", previewPart?.index ?? 1))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        closePreview()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if let player {
                    MacPlayerSurface(player: player)
                        .frame(height: 420)
                }

                HStack(spacing: 10) {
                    Button {
                        if (player?.rate ?? 0) == 0 {
                            player?.play()
                        } else {
                            player?.pause()
                        }
                    } label: {
                        Image(systemName: (player?.rate ?? 0) == 0 ? "play.fill" : "pause.fill")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.bordered)
                    Text(previewPart?.timeLabel ?? "")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.5))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .frame(width: 760)
            .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 30, y: 12)
        }
    }
}
