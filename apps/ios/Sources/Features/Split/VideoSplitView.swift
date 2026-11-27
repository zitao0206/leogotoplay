import AVFoundation
import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// V5.0：一键分割视频（iOS），功能对齐 macOS 端。
/// 选片 → 选段数（2–20，每段至少 1 秒）→ 分割 → 预览 / 存入视频库 / 保存到相册。
struct VideoSplitView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    /// Debug 入口：直接带一个视频进来
    var debugURL: URL?

    @State private var photoItem: PhotosPickerItem?
    @State private var sourceURL: URL?
    @State private var sourceTitle = ""
    @State private var duration: Double = 0
    @State private var parts = 2

    @State private var isRunning = false
    @State private var progress: Double = 0
    @State private var phaseText = ""
    @State private var result: SplitResult?
    @State private var errorText: String?
    @State private var toastMessage: String?

    @State private var showLibraryPicker = false
    @State private var shareURL: URL?

    private let partsKey = VideoSplitPrefs.partsKey

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    headerCard
                    if isRunning { progressCard }
                    if let result { resultCard(result) }
                    if let errorText { errorCard(errorText) }
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.vertical, 16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(L("一键分割视频"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { close() }
                }
            }
            .toast($toastMessage)
            .onChange(of: photoItem) { item in
                guard let item else { return }
                Task { await preparePhoto(item) }
            }
            .sheet(isPresented: $showLibraryPicker) {
                splitLibraryPicker
            }
            .sheet(item: Binding(
                get: { shareURL.map(SplitShare.init) },
                set: { if $0 == nil { shareURL = nil } }
            )) { item in
                ActivitySheet(url: item.url)
            }
            .task {
                parts = max(VideoSplitter.minParts, min(parts, VideoSplitter.maxParts))
                if let debugURL { await configure(url: debugURL, title: debugURL.lastPathComponent) }
            }
        }
    }

    // MARK: - 头部

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "scissors")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.accent)
                Text(L("把一段视频按时间均分成 N 段，先走无损透传，失败再退回重编码。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if sourceURL == nil {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .videos, photoLibrary: .shared()) {
                        pickerLabel(icon: "photo.on.rectangle", title: L("从相册选片"))
                    }
                    Button {
                        showLibraryPicker = true
                    } label: {
                        pickerLabel(icon: "square.grid.2x2", title: L("从视频库选片"))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "film")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sourceTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(L("时长 {1}", splitStamp(duration)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L("重选")) {
                        result.map(VideoSplitter.cleanUp)
                        result = nil
                        errorText = nil
                        sourceURL = nil
                        sourceTitle = ""
                        duration = 0
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
            }

            if duration > 0 {
                Divider()
                partsRow
                Divider()
                detailRow
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
    }

    private func pickerLabel(icon: String, title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.footnote.weight(.semibold))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity)
        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }

    private var maxParts: Int { VideoSplitter.maxPartsAllowed(duration: duration) }

    private var partsRow: some View {
        HStack {
            Text(L("分成几段"))
                .font(.subheadline)
            Spacer()
            HStack(spacing: 14) {
                stepButton("minus") { parts = max(VideoSplitter.minParts, parts - 1) }
                Text("\(parts)")
                    .font(.system(size: 18, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 28)
                stepButton("plus") { parts = min(maxParts, parts + 1) }
            }
        }
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 30, height: 30)
                .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isRunning)
    }

    private var detailRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            infoLine(L("每段约 {1}", splitStamp(duration / Double(max(parts, 1)))))
            infoLine(L("共 {1} 段，预计 {2}", parts, VideoSplitter.estimateLabel(VideoSplitter.estimate(duration: duration, parts: parts))))
            infoLine(L("原片不会被修改；分割产物只在关闭页面时自动删除"))
        }
    }

    private func infoLine(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: - 进度

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(phaseText)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("\(Int(progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: progress)
                .tint(Theme.accent)
            Text(L("正在分割，请不要锁屏或切换 App"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Button(L("取消分割")) { isRunning = false }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
    }

    private func errorCard(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.red.opacity(0.10))
            )
    }

    // MARK: - 结果

    private func resultCard(_ result: SplitResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("分割完成 · {1} 段", result.parts.count))
                    .font(.headline)
                Spacer()
                Button(L("存入视频库")) { saveToLibrary(result) }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderless)
            }

            ForEach(result.parts) { part in
                partRow(part)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
    }

    private func partRow(_ part: SplitPart) -> some View {
        HStack(spacing: 12) {
            Text("\(part.index)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.accent)
                .frame(width: 24, height: 24)
                .background(Theme.accent.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(part.timeLabel)
                    .font(.subheadline.weight(.medium).monospacedDigit())
                Text("\(L("时长")) \(splitStamp(part.duration)) · \(part.fileSize.fileSizeText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            Button {
                if let url = part.url { shareURL = url }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.borderless)

            Button {
                guard let url = part.url else { return }
                Task {
                    do {
                        try await VideoSplitter.saveToPhotos(url)
                        toastMessage = L("已保存到相册")
                    } catch {
                        toastMessage = error.localizedDescription
                    }
                }
            } label: {
                Image(systemName: "photo.badge.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 6)
    }

    // MARK: - 选片

    private var splitLibraryPicker: some View {
        NavigationStack {
            List(library.videos) { item in
                Button {
                    showLibraryPicker = false
                    Task { await configure(url: item.fileURL, title: item.title) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "film")
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).lineLimit(1)
                            Text(splitStamp(item.duration))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(L("从视频库选片"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消")) { showLibraryPicker = false }
                }
            }
            .overlay {
                if library.videos.isEmpty {
                    Text(L("视频库是空的"))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 流程

    private func preparePhoto(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        do {
            let url = try await VideoImporter.prepare(from: item)
            await configure(url: url, title: L("相册视频"))
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func configure(url: URL, title: String) async {
        do {
            let asset = AVURLAsset(url: url)
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, seconds > 0 else { throw VideoSplitError.noVideoTrack }
            sourceURL = url
            sourceTitle = title
            duration = seconds
            parts = max(VideoSplitter.minParts, min(parts, VideoSplitter.maxPartsAllowed(duration: seconds)))
            errorText = nil
            result.map(VideoSplitter.cleanUp)
            result = nil
            await start(auto: true)
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// 选完片直接开跑（Mac 端也是选完即分）
    private func start(auto: Bool) async {
        guard let sourceURL, !isRunning else { return }
        isRunning = true
        progress = 0
        phaseText = L("准备中…")
        errorText = nil
        do {
            let split = try await VideoSplitter.run(url: sourceURL, parts: parts) { value, text in
                progress = value
                phaseText = text
            }
            result = split
            isRunning = false
        } catch is CancellationError {
            isRunning = false
            errorText = L("已取消分割")
        } catch {
            isRunning = false
            errorText = error.localizedDescription
        }
    }

    private func saveToLibrary(_ result: SplitResult) {
        Task {
            do {
                for part in result.parts {
                    guard let url = part.url else { continue }
                    try await library.importExport(
                        fileURL: url,
                        title: "\(result.baseName)-\(part.index)"
                    )
                }
                toastMessage = L("已存入视频库")
            } catch {
                toastMessage = error.localizedDescription
            }
        }
    }

    private func close() {
        isRunning = false
        result.map(VideoSplitter.cleanUp)
        dismiss()
    }
}

private struct SplitShare: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// UIActivityViewController 包装（分享 / 存储到「文件」）
private struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
