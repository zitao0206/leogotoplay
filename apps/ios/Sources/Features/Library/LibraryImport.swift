import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// 一次待导入的相册视频。只持有 PhotosPicker 的选择结果，真正的导出推迟到点击“导入”之后。
struct LibraryImportCandidate: Identifiable {
    let id = UUID()
    let title: String
    let photoItem: PhotosPickerItem
}

/// 持有本轮导入过程中产生的暂存文件，直到确认结束、取消或导入走完。
final class LibraryImportBatch: Identifiable {
    let id = UUID()
    let candidates: [LibraryImportCandidate]
    private(set) var stagedURLs: [URL] = []
    private(set) var isConsumed = false

    init(candidates: [LibraryImportCandidate]) {
        self.candidates = candidates
    }

    func registerStaged(_ url: URL) {
        stagedURLs.append(url)
    }

    func consume() {
        isConsumed = true
    }

    func cleanup(force: Bool = false) {
        guard force || !isConsumed else { return }
        for url in stagedURLs {
            VideoImporter.cleanTemporaryFile(at: url)
        }
        stagedURLs.removeAll()
    }
}

/// 多选后的导入确认页：先让用户核对文件与体积，再开始逐条复制入库。
struct LibraryImportConfirmationSheet: View {
    let batch: LibraryImportBatch
    @Binding var progress: LibraryImportProgress?
    let onConfirm: (LibraryImportBatch) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                // 导入过程中仍保留刚才核对的文件列表，进度卡浮在列表上，
                // 而不是把列表换成一整页空白。
                confirmationList

                if let progress {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()

                    VStack {
                        Spacer(minLength: 0)
                        LibraryImportProgressCard(progress: progress)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(progress == nil ? L("添加视频") : L("正在导入…"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if progress == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("取消")) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("导入 {1} 个文件", batch.candidates.count)) {
                            batch.consume()
                            onConfirm(batch)
                        }
                    }
                }
            }
        }
        .tint(Theme.accent)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(progress != nil)
    }

    private var confirmationList: some View {
            List {
                Section {
                    ForEach(batch.candidates) { candidate in
                        row(candidate)
                    }
                } header: {
                    Text(L("已选择 {1} 个文件", batch.candidates.count))
                } footer: {
                    Text(L("导入后将复制到 App 内，不依赖原文件"))
                }

            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
    }

    private func row(_ candidate: LibraryImportCandidate) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle")
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.accent.opacity(0.12))
                )

            Text(candidate.title)
                .font(.body)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 4)

            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.accent)
        }
        .padding(.vertical, 6)
    }
}

/// 用户主动导入时的逐条进度；与 LibraryStore 的布尔状态分开，避免多条视频之间闪烁。
struct LibraryImportProgress {
    enum Stage {
        case reading
        case importing
        case finished
    }

    var processed: Int
    let total: Int
    var succeeded: Int
    var failed: Int
    var currentTitle: String
    var stage: Stage
    /// 当前这一条内部的粗粒度进度：读文件 0，已暂存 0.5，入库完成后 processed + 1。
    var currentFraction: Double
    var failureMessage: String?

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, (Double(processed) + currentFraction) / Double(total)))
    }

    var isFinished: Bool { processed >= total }
}

/// 导入进度卡片：确认页内与页面遮罩共用同一套排版。
struct LibraryImportProgressCard: View {
    let progress: LibraryImportProgress

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                if !progress.isFinished {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.accent)
                }
                Text(statusText)
                    .font(.subheadline.weight(.medium))
            }

            if !progress.isFinished && !progress.currentTitle.isEmpty {
                Text(progress.currentTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            ProgressView(value: progress.fraction)
                .tint(Theme.accent)

            Text("\(Int(progress.fraction * 100))%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

            if progress.failed > 0 {
                Text(L("已导入 {1} 个，{2} 个失败", progress.succeeded, progress.failed))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if let failure = progress.failureMessage, !failure.isEmpty {
                    Text(failure)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            }
        }
        .padding(22)
        .frame(maxWidth: 280)
        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var statusText: String {
        if progress.isFinished { return L("导入完成") }
        let current = min(progress.total, progress.processed + 1)
        switch progress.stage {
        case .reading:
            return L("正在读取 {1} / {2}", current, progress.total)
        case .importing, .finished:
            return L("正在导入 {1} / {2}", current, progress.total)
        }
    }
}
