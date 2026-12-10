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
    let onConfirm: (LibraryImportBatch) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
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
                        Text(L("支持 MP4、MOV、M4V 及常见音频格式"))
                        Text(L("导入后将复制到 App 内，不依赖原文件"))
                    }
                }

            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .navigationTitle(L("添加文件"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("导入 {1} 个文件", batch.candidates.count)) {
                        batch.consume()
                        onConfirm(batch)
                        dismiss()
                    }
                }
            }
        }
        .tint(Theme.accent)
        .presentationDetents([.medium, .large])
        .onDisappear {
            if !batch.isConsumed { batch.cleanup() }
        }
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

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(processed) / Double(total)))
    }

    var isFinished: Bool { processed >= total }
}
