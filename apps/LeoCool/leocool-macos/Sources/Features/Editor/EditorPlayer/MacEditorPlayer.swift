import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoCoolKit

extension MacEditorView {
    // MARK: - 右栏

    var playerColumn: some View {
        ZStack(alignment: .topTrailing) {
            Color.black

            VStack(spacing: 0) {
                canvas
                if model.hasClips {
                    playerBar
                }
            }

            exportButton
                .padding(.top, 8)
                .padding(.trailing, 12)
        }
        // 顶栏那行时间码去掉了（播放条上本来就有），载入中的转圈挪到画面左上角
        .overlay(alignment: .topLeading) {
            if model.isLoading {
                MediaPreparationIndicator(model.mediaPreparation)
                    .controlSize(.small)
                    .padding(.top, 10)
                    .padding(.leading, 12)
            }
        }
    }

    var canvas: some View {
        ZStack {
            Color.black
                .contentShape(Rectangle())
                .onTapGesture { clearSelections() }
            if model.hasClips {
                // 时间轴里有素材的原文件不见了：预览区整块换成「媒体丢失」（剪映同款），
                // 播放键停用，等用户把原文件放回去再自动恢复
                if model.hasMissingFootage {
                    MacMissingMedia(size: .canvas)
                        .onTapGesture { clearSelections() }
                } else {
                    MacPlayerSurface(player: model.player)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.22))
                    Text(T("还没有载入视频"))
                        .font(.callout)
                        .foregroundStyle(Color.white.opacity(0.4))
                }
                .onTapGesture { clearSelections() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var playerBar: some View {
        // V2.8.0：播放 / 暂停键居中放大（52pt 圆钮 + 品牌色渐变），时间码靠左、回到开头靠右
        ZStack {
            HStack(spacing: 10) {
                Text(model.currentTime.timecode)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
                Text("/")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.3))
                Text(model.outputDuration.timecode)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))

                Spacer(minLength: 0)

                Button(T("回到开头")) { model.seek(to: 0) }
                    .buttonStyle(.link)
                    .font(.system(size: 12, weight: .medium))
            }

            Button {
                model.togglePlay()
            } label: {
                ZStack {
                    Circle()
                        .fill(MacTheme.accentGradient)
                        .frame(width: 52, height: 52)
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.hasMissingFootage)
            .opacity(model.hasMissingFootage ? 0.45 : 1)
            .help(model.hasMissingFootage ? T("素材的原文件不见了，播放和导出都停用")
                                          : T("播放 / 暂停（空格键）"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(height: 68)
        .background(Color.black)
    }

    var exportButton: some View {
        VStack(alignment: .trailing, spacing: 6) {
            // 主按钮：每次都先弹配置页（标题 / 目录 / 分辨率 / 帧率 / 码率 / 编码 / 格式），
            // 确认后才开始渲染；不要用「记住上次配置直接开跑」，用户会看不到配置页。
            // 以前旁边还挂了个小箭头按钮，点了做的是同一件事（都是打开配置页），纯属重复入口，已删。
            Button {
                presentExportConfig()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                    Text(T("导出"))
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(MacTheme.accentGradient, in: Capsule())
                .contentShape(Capsule())
                .opacity(model.canExport ? 1 : 0.45)
            }
            .buttonStyle(.plain)
            .disabled(!model.canExport)
            .help(model.hasMissingFootage ? T("素材的原文件不见了，先恢复再导出")
                                          : T("导出设置与导出"))

            // 导出进度只在导出弹框里显示，右上角不再重复一条进度条
        }
    }
}
