import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacBatchCompressView {
    // MARK: - 顶部

    var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.stack.badge.minus")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(MacTheme.accent)
            Text(T("批量压缩"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            if !vm.jobs.isEmpty {
                Text(T("{1} 个视频", vm.jobs.count))
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .buttonStyle(.plain)
            .help(T("关闭"))
        }
        .padding(.horizontal, MacTheme.pagePadding)
        .padding(.vertical, 13)
        .background(MacTheme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
        }
    }

    // MARK: - 导入卡片

    var importCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "film.stack")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
                Text(T("要压缩的视频"))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                if !vm.jobs.isEmpty {
                    Button {
                        vm.clearAll()
                    } label: {
                        Text(T("清空"))
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunning)
                }
            }

            if vm.jobs.isEmpty {
                emptyImportArea
            } else {
                jobList
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// 空态：中央虚线引导区 + 选文件按钮
    private var emptyImportArea: some View {
        VStack(spacing: 12) {
            Image(systemName: vm.isPreparing ? "hourglass" : "square.and.arrow.down")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(MacTheme.accent)
                .frame(width: 60, height: 60)
                .background(MacTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(vm.isPreparing ? T("读取视频中…") : T("把视频拖到这里"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text(T("支持多个视频"))
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.5))
            Button {
                pickFiles()
            } label: {
                Text(T("选择视频…"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(MacTheme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(vm.isPreparing || vm.isRunning)
            Text(T("MP4 · MOV · M4V"))
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.35))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(MacTheme.accent.opacity(0.3), lineWidth: 1.2)
        )
    }

    /// 已导入列表：每行缩略图 + 文件名 + 大小·时长 + 状态 + 删除
    private var jobList: some View {
        VStack(spacing: 6) {
            ForEach(Array(vm.jobs.enumerated()), id: \.element.id) { _, job in
                jobRow(job)
            }
            HStack(spacing: 8) {
                Button {
                    pickFiles()
                } label: {
                    Label(T("添加视频"), systemImage: "plus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MacTheme.accent)
                }
                .buttonStyle(.plain)
                .disabled(vm.isRunning || vm.isPreparing)
                Spacer()
                let total = vm.jobs.reduce(Int64(0)) { $0 + $1.fileSize }
                Text(T("共 {1} 个 · {2}", vm.jobs.count, ByteCountFormatter.string(fromByteCount: total, countStyle: .file)))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func jobRow(_ job: MacBatchJob) -> some View {
        HStack(spacing: 10) {
            MacBatchThumbView(url: job.sourceURL)
                .frame(width: 46, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(job.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(job.sizeLabel) · \(job.durationLabel)")
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            Spacer(minLength: 0)

            statusBadge(job)

            Button {
                vm.remove(id: job.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(vm.isRunning)
            .help(T("移除"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    private func statusBadge(_ job: MacBatchJob) -> some View {
        switch job.status {
        case .waiting:
            EmptyView()
        case .compressing:
            Text(T("压缩中 {1}%", Int((job.progress * 100).rounded())))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(MacTheme.accent)
        case .done:
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill")
                Text(T("完成"))
            }
            .font(.caption2)
            .foregroundStyle(Color(hex: 0x4ADE80))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(Color(hex: 0xFF6B6B))
                .help(job.error ?? T("压缩失败"))
        }
    }

    // MARK: - 配置卡片

    var configCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 档位
            VStack(alignment: .leading, spacing: 9) {
                Text(T("压缩档位"))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                HStack(spacing: 8) {
                    ForEach(MacBatchPreset.allCases) { preset in
                        Button {
                            vm.preset = preset
                        } label: {
                            VStack(spacing: 3) {
                                Text(preset.title)
                                    .font(.caption.weight(.semibold))
                                Text(preset.hint)
                                    .font(.caption2)
                                    .foregroundStyle(vm.preset == preset ? Color.white.opacity(0.7) : Color.white.opacity(0.4))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(vm.preset == preset ? MacTheme.accent : Color.white.opacity(0.06))
                            )
                            .foregroundStyle(vm.preset == preset ? .white : Color.white.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.isRunning)
                    }
                }
                Text(T("档位只选一次，会套用到每一个视频；保留各自文件名，不覆盖原片。"))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)

            // 目标目录
            VStack(alignment: .leading, spacing: 9) {
                Text(T("保存到"))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 15))
                        .foregroundStyle(MacTheme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.destination.lastPathComponent)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                        Text(vm.destination.path)
                            .font(.caption2)
                            .foregroundStyle(Color.white.opacity(0.4))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Button {
                        chooseDestination()
                    } label: {
                        Text(T("更改…"))
                            .font(.caption)
                            .foregroundStyle(MacTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunning)
                }
                .padding(10)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 底部栏

    var bottomBar: some View {
        HStack(spacing: 12) {
            if vm.isRunning {
                ProgressView().controlSize(.small)
                Text(T("正在压缩，完成后会在这里显示结果…"))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.55))
            } else {
                Text(T("压缩在本地完成，不会上传任何文件。"))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            Spacer()
            Button {
                beginCompress()
            } label: {
                Text(T("开始压缩 · {1} 个", vm.jobs.count))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(MacTheme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(vm.jobs.isEmpty || vm.isRunning || vm.isPreparing)
            .opacity(vm.jobs.isEmpty ? 0.45 : 1)
            .keyboardShortcut(.return, modifiers: [])
        }
        .padding(.horizontal, MacTheme.pagePadding)
        .padding(.vertical, 13)
        .background(.ultraThinMaterial.opacity(0.9))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
        }
    }
}
