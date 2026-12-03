import AppKit
import AVFoundation
import LeogotoPlayCore
import Speech
import SwiftUI
import Vision

extension MacTextExtractView {
    // MARK: 结果页

    func resultScreen(_ result: MacTextExtractResult) -> some View {
        VStack(spacing: 0) {
            header(
                title: T("提取结果"),
                trailing: AnyView(
                    HStack(spacing: 10) {
                        Button(T("复制全部文字")) {
                            // V6.9：复制全部文字是高级功能，未订阅先引导订阅
                            guard requireSubscription($showProAlert) else { return }
                            copyAll(result)
                        }
                        .buttonStyle(MacTextAccentButtonStyle())
                        .disabled(result.lines.isEmpty)
                        Button(T("导出 txt…")) {
                            // V6.9：导出 txt 同样属于「拿走结果」
                            guard requireSubscription($showProAlert) else { return }
                            exportTxt(result)
                        }
                        .buttonStyle(.bordered)
                        .disabled(result.lines.isEmpty)
                        Button(T("关闭")) { onClose() }
                            .buttonStyle(.bordered)
                    }
                )
            )

            HStack(spacing: 10) {
                infoChip(icon: "text.alignleft", text: T("共 {1} 条", result.lines.count))
                infoChip(icon: "textformat", text: T("画面 {1}", result.screenCount))
                infoChip(icon: "waveform", text: T("语音 {1}", result.speechCount))
                Spacer()
                Button(T("再提一次")) {
                    self.result = nil
                    sourceURL = nil
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.6))
            }
            .padding(.horizontal, MacTheme.pagePadding)
            .padding(.vertical, 10)

            if !result.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(result.warnings, id: \.self) { warning in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(MacTheme.accent)
                            Text(warning)
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.bottom, 6)
            }

            if result.lines.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "text.magnifyingglass")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.3))
                    Text(T("没提取到文字"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(T("这个视频里没有识别到可见的字幕，声音也没转出内容。"))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(result.lines) { line in
                            lineRow(line)
                        }
                    }
                    .padding(.horizontal, MacTheme.pagePadding)
                    .padding(.bottom, 20)
                }
            }
        }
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

    func lineRow(_ line: MacExtractedLine) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(line.timeLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.45))
                Text(line.source.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(line.source == .screen ? MacTheme.accent : Color(red: 0.45, green: 0.68, blue: 1))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (line.source == .screen ? MacTheme.accent : Color(red: 0.45, green: 0.68, blue: 1)).opacity(0.14),
                        in: Capsule()
                    )
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(line.text, forType: .string)
                    showToast(T("已复制这一条"))
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.4))
                }
                .buttonStyle(.plain)
                .help(T("复制这一条"))
            }
            Text(line.text)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
