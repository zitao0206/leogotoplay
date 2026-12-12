import AppKit
import AVFoundation
import LeogotoPlayCore
import SwiftUI

extension MacVideoSplitView {
    // MARK: 选片页

    var setupScreen: some View {
        VStack(spacing: 0) {
            header(title: T("一键分割视频"), trailing: nil)

            ScrollView {
                VStack(spacing: 16) {
                    introCard
                    pickCard
                    partsCard
                    planCard
                    noteCard
                }
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.vertical, 16)
                .padding(.bottom, 16)
            }

            bottomBar
        }
    }

    func header(title: String, trailing: AnyView?) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            if let trailing { trailing }
        }
        .padding(.horizontal, MacTheme.pagePadding)
        .padding(.vertical, 12)
        .background(MacTheme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
        }
    }

    var introCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "scissors")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 38, height: 38)
                    .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(T("把一条长视频切成几段"))
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(T("按时长均分，每段都是能单独播放的文件"))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                bullet(T("默认切 2–6 份，也可以手动分到 20 份"))
                bullet(T("帧精确切割：按原片码率重编码一次，总体积和原片基本一致"))
                bullet(T("每段不到 1 秒时会拦住，建议去剪辑页面手动改"))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle()
                .fill(MacTheme.accent.opacity(0.6))
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var pickCard: some View {
        Button {
            Task { @MainActor in pickVideo() }
        } label: {
            VStack(spacing: 10) {
                Image(systemName: isPreparing ? "hourglass" : (sourceURL == nil ? "plus" : "checkmark"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 54, height: 54)
                    .background(MacTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if let sourceURL {
                    Text(sourceURL.lastPathComponent)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(T("时长 {1} · 点一下换别的视频", splitStamp(sourceDuration)))
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.5))
                } else {
                    Text(isPreparing ? T("读取视频中…") : T("选择一个视频文件"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(T("只读取，不改动原视频"))
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)
            .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(MacTheme.accent.opacity(0.28), lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
        .disabled(isPreparing || isProcessing)
    }

    var partsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label(T("分成几份"), systemImage: "square.split.2x1")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text(T("最多 {1} 份", MacVideoSplitter.maxParts))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.4))
            }

            HStack(spacing: 8) {
                ForEach([2, 3, 4, 5, 6], id: \.self) { value in
                    Button {
                        parts = value
                    } label: {
                        Text(T("{1} 份", value))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(parts == value ? .white : Color.white.opacity(0.7))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(parts == value ? MacTheme.accent : Color.white.opacity(0.07))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)

            HStack(spacing: 10) {
                Text(T("手动份数"))
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.6))
                Spacer()
                stepperButton("minus") { parts = max(MacVideoSplitter.minParts, parts - 1) }
                Text(T("{1} 份", parts))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 46)
                stepperButton("plus") { parts = min(MacVideoSplitter.maxParts, parts + 1) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    func stepperButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.75))
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(symbol == "minus" ? parts <= MacVideoSplitter.minParts : parts >= MacVideoSplitter.maxParts)
        .opacity(symbol == "minus" && parts <= MacVideoSplitter.minParts ? 0.4 : 1)
        .opacity(symbol == "plus" && parts >= MacVideoSplitter.maxParts ? 0.4 : 1)
    }

    /// 分段预览 + 太短提示
    var planCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(T("分段预览"), systemImage: "list.number")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                if sourceDuration > 0 {
                    Text(T("每段约 {1}", partDurationText))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            }

            if sourceURL == nil {
                Text(T("先选一个视频，这里会列出切完的每一段。"))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.4))
            } else {
                if isTooShort {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(MacTheme.accent)
                        Text(T("视频长度太短：{1} 分成 {2} 份，每段不到 1 秒。建议去剪辑页面手动编辑。", splitStamp(sourceDuration), parts))
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.72))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MacTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(plannedParts) { part in
                            HStack(spacing: 10) {
                                Text("\(part.index)")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.55))
                                    .frame(width: 22)
                                Text(part.timeLabel)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.45))
                                Spacer()
                                Text(part.duration.shortDuration)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.55))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 190)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(T("说明"), systemImage: "info.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.55))
            Text(T("切割是帧精确的：每段从您选的位置开始，按原片码率重新编码一次，几段加起来和原片体积基本一致。切完的文件要「导出到 Library」或「导出到文件夹」才会留下来。"))
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    var bottomBar: some View {
        HStack(spacing: 12) {
            if isTooShort {
                Label(T("视频太短，不能这么分"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            Spacer()
            Button(T("开始分割")) {
                begin()
            }
            .buttonStyle(MacSplitAccentButtonStyle())
            .disabled(sourceURL == nil || isPreparing || isTooShort)
            .opacity(sourceURL == nil || isTooShort ? 0.5 : 1)
            .keyboardShortcut(.return, modifiers: [])
        }
        .padding(.horizontal, MacTheme.pagePadding)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial.opacity(0.9))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
        }
    }
}

extension MacVideoSplitView {
    // MARK: 计算

    var isTooShort: Bool {
        sourceURL != nil && sourceDuration > 0 && sourceDuration / Double(parts) < MacVideoSplitter.minPartDuration
    }

    var plannedParts: [MacSplitPart] {
        MacVideoSplitter.plan(duration: sourceDuration, parts: parts)
    }

    var partDurationText: String {
        (sourceDuration / Double(parts)).shortDuration
    }
}
