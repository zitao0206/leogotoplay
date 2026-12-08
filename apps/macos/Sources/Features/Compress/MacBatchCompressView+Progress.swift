import AppKit
import SwiftUI
import LeogotoPlayCore

extension MacBatchCompressView {
    /// 运行中 / 完成后的覆盖页：顶部总进度 + 队列逐条状态 + 结果汇总。
    var progressScreen: some View {
        ZStack {
            MacTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                progressHeader
                ScrollView {
                    VStack(spacing: 14) {
                        summaryCard
                        queueCard
                    }
                    .padding(.horizontal, MacTheme.pagePadding)
                    .padding(.vertical, 16)
                }
                progressBottomBar
            }
        }
    }

    private var progressHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: vm.isRunning ? "arrow.triangle.2.circlepath" : (vm.failedCount > 0 ? "checkmark.circle" : "checkmark.circle.fill"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(vm.failedCount > 0 && !vm.isRunning ? Color(hex: 0xFF6B6B) : MacTheme.accent)
            Text(vm.isRunning ? T("正在压缩") : T("压缩完成"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            if vm.isRunning {
                Button {
                    vm.cancel()
                } label: {
                    Text(T("取消"))
                        .font(.footnote)
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, MacTheme.pagePadding)
        .padding(.vertical, 13)
        .background(MacTheme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
        }
    }

    private var summaryCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(T("总进度"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(T("{1} / {2}", vm.doneCount + vm.failedCount, vm.jobs.count))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule()
                        .fill(MacTheme.accent)
                        .frame(width: max(0, geo.size.width * CGFloat(vm.overallProgress)))
                }
            }
            .frame(height: 8)

            HStack(spacing: 16) {
                statChip(value: "\(vm.doneCount)", label: T("成功"), color: Color(hex: 0x4ADE80))
                statChip(value: "\(vm.failedCount)", label: T("失败"), color: Color(hex: 0xFF6B6B))
                if !vm.isRunning && vm.doneCount > 0 {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(ByteCountFormatter.string(fromByteCount: vm.totalSourceSizeOfDone, countStyle: .file))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.45))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.35))
                            Text(ByteCountFormatter.string(fromByteCount: vm.totalOutputSize, countStyle: .file))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color(hex: 0x4ADE80))
                        }
                        Text(T("共省 {1}", ByteCountFormatter.string(
                            fromByteCount: max(0, vm.totalSourceSizeOfDone - vm.totalOutputSize),
                            countStyle: .file)))
                            .font(.caption2)
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
            }
        }
        .padding(16)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func statChip(value: String, label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(value)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.5))
        }
    }

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(T("压缩队列"))
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)

            VStack(spacing: 6) {
                ForEach(Array(vm.jobs.enumerated()), id: \.element.id) { index, job in
                    progressRow(index: index, job: job)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func progressRow(index: Int, job: MacBatchJob) -> some View {
        HStack(spacing: 10) {
            // 状态图标
            ZStack {
                switch job.status {
                case .waiting:
                    Circle()
                        .stroke(Color.white.opacity(0.25), lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                    Text("\(index + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.5))
                case .compressing:
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 22, height: 22)
                case .done:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color(hex: 0x4ADE80))
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color(hex: 0xFF6B6B))
                }
            }
            .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(job.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(job.status == .waiting ? Color.white.opacity(0.45) : .white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    // 原始体积：紧跟文件名，让「压缩前」一眼可见；文件名过长时优先压缩文件名
                    Text(job.sizeLabel)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.4))
                        .fixedSize()
                        .layoutPriority(1)
                }
                if job.status == .compressing {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.1))
                            Capsule()
                                .fill(MacTheme.accent)
                                .frame(width: max(0, geo.size.width * CGFloat(job.progress)))
                        }
                    }
                    .frame(height: 4)
                } else if job.status == .failed {
                    Text(job.error ?? T("压缩失败"))
                        .font(.caption2)
                        .foregroundStyle(Color(hex: 0xFF6B6B).opacity(0.8))
                        .lineLimit(1)
                } else if job.status == .done {
                    Text(T("已保存到目标目录"))
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.4))
                }
            }
            Spacer(minLength: 0)

            sizeTrailing(job)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            job.status == .compressing
                ? MacTheme.accent.opacity(0.10)
                : Color.white.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(job.status == .compressing ? MacTheme.accent.opacity(0.35) : .clear, lineWidth: 1)
        )
    }

    /// 每行右侧：完成后展示「压缩后体积 + 变化百分比」，与标题旁的原始体积形成前后对比；
    /// 压缩中显示百分比，等待 / 失败留空避免误导。纯数字与符号，无需额外的本地化词条。
    @ViewBuilder
    private func sizeTrailing(_ job: MacBatchJob) -> some View {
        if job.status == .done {
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.3))
                    Text(job.outputSizeLabel)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color(hex: 0x4ADE80))
                }
                if let change = job.sizeChangeLabel {
                    let tint: Color = change.isSaving ? Color(hex: 0x4ADE80) : Color(hex: 0xFFB86B)
                    Text(change.text)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(tint.opacity(0.15), in: Capsule())
                }
            }
            .fixedSize()
        } else if job.status == .compressing {
            Text("\(Int((job.progress * 100).rounded()))%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(MacTheme.accent)
        }
    }

    private var progressBottomBar: some View {
        HStack(spacing: 12) {
            if vm.isRunning {
                Text(T("逐条压缩中，失败项会自动跳过，不影响其他视频。"))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.45))
            } else {
                Button {
                    vm.revealInFinder()
                } label: {
                    Label(T("在访达中查看"), systemImage: "folder")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(MacTheme.accent)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    vm.clearAll()
                } label: {
                    Text(T("再压一批"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(MacTheme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, MacTheme.pagePadding)
        .padding(.vertical, 13)
        .background(.ultraThinMaterial.opacity(0.9))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
        }
    }
}
