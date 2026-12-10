import SwiftUI
import LeogotoPlayCore

/// 一次待导入的视频。相册来源已经是 App 临时副本；文件来源仍指向系统文件选择器返回的 URL。
struct LibraryImportCandidate: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let fileSize: Int64
    let source: VideoSource

    var sizeLabel: String { fileSize.fileSizeText }
    var isAudio: Bool { VideoItem.isAudioFileName(url.lastPathComponent) }
}

/// 持有本轮导入需要的 security scope 和临时文件，直到确认导入结束或确认页被取消。
final class LibraryImportBatch: Identifiable {
    let id = UUID()
    let candidates: [LibraryImportCandidate]
    private let scopedURLs: [URL]
    private let temporaryURLs: [URL]
    private(set) var isConsumed = false

    init(candidates: [LibraryImportCandidate], scopedURLs: [URL] = [], temporaryURLs: [URL] = []) {
        self.candidates = candidates
        self.scopedURLs = scopedURLs
        self.temporaryURLs = temporaryURLs
    }

    var totalSize: Int64 { candidates.reduce(Int64(0)) { $0 + $1.fileSize } }

    func consume() {
        isConsumed = true
    }

    func cleanup(force: Bool = false) {
        guard force || !isConsumed else { return }
        for url in scopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
        for url in temporaryURLs {
            VideoImporter.cleanTemporaryFile(at: url)
        }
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
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("共 {1}", batch.totalSize.fileSizeText))
                        Text(L("支持 MP4、MOV、M4V 视频"))
                        Text(L("导入后将复制到 App 内，不依赖原文件"))
                    }
                }

            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
    }

    private func row(_ candidate: LibraryImportCandidate) -> some View {
        HStack(spacing: 12) {
            Image(systemName: candidate.isAudio ? "waveform.fill" : (candidate.source == .photos ? "photo.on.rectangle" : "video.fill"))
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.accent.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.title)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(candidate.sizeLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.accent)
        }
        .padding(.vertical, 2)
    }
}

/// 用户主动导入时的逐条进度；与 LibraryStore 的布尔状态分开，避免多条视频之间闪烁。
struct LibraryImportProgress {
    var processed: Int
    let total: Int
    var succeeded: Int
    var failed: Int
    var currentTitle: String
    var failureMessage: String?

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(processed) / Double(total)))
    }

    var isFinished: Bool { processed >= total }
}

/// 导入进度卡片：确认页内与页面遮罩共用同一套排版。
struct LibraryImportProgressCard: View {
    let progress: LibraryImportProgress

    var body: some View {
        VStack(spacing: 12) {
            Text(progress.isFinished ? L("导入完成") : L("正在导入 {1} / {2}", progress.processed, progress.total))
                .font(.subheadline.weight(.medium))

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
}
