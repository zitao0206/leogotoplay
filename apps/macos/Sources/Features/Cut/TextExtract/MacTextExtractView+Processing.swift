import AppKit
import AVFoundation
import LeogotoPlayCore
import Speech
import SwiftUI
import Vision

extension MacTextExtractView {
    // MARK: 确认 / 处理

    var confirmOverlay: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture {}

            VStack(spacing: 14) {
                Text(T("开始提取？"))
                    .font(.headline)
                    .foregroundStyle(.white)

                Text(T("时长 {1} · {2}", sourceDuration.timecode, optionSummary))
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.55))

                VStack(spacing: 2) {
                    Text(T("预计需要"))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.5))
                    Text(estimateText.isEmpty ? T("几秒") : estimateText)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(MacTheme.accent)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)

                Text(T("声音转写要用系统语音识别，第一次会弹权限请求。"))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.42))

                HStack(spacing: 10) {
                    Button {
                        showConfirm = false
                        sourceURL = nil
                    } label: {
                        Text(T("取消"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showConfirm = false
                        start()
                    } label: {
                        Text(T("开始提取"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .frame(width: 350)
            .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.4), radius: 26, y: 10)
        }
    }

    var optionSummary: String {
        switch (includeScreen, includeSpeech) {
        case (true, true): return T("画面 + 声音")
        case (true, false): return T("只取画面文字")
        case (false, true): return T("只转写声音")
        default: return T("画面 + 声音")
        }
    }

    var processingMask: some View {
        ZStack {
            Color(red: 0.052, green: 0.052, blue: 0.058)
                .ignoresSafeArea()
            VStack(spacing: 24) {
                ProgressView()
                    .controlSize(.large)
                    .tint(MacTheme.accent)
                Text(T("文字提取中 {1}%", Int(progress * 100)))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text(phaseText)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.42))

                ProgressView(value: progress)
                    .frame(width: 280)
                    .tint(MacTheme.accent)

                Button(T("停止提取")) { showCancelAlert = true }
                    .buttonStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .transition(.opacity)
    }
}
