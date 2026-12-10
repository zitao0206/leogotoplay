import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

/// 文件夹详情：展示该文件夹下的视频，支持移动、重命名、删除。
struct FolderDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage(TabPrefs.showCutKey) private var showCut = true
    @Environment(\.dismiss) private var dismiss
    private let config = AppConfig.current

    let folderID: UUID
    private let initialName: String

    @State private var textEdit: TextEditRequest?
    @State private var moveTarget: VideoItem?
    @State private var route: LibraryRoute?
    @State private var pendingDelete: DeleteRequest?
    @State private var showDeleteDialog = false
    @State private var openSwipeRow: UUID?
    @State private var toastMessage: String?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var pendingImportBatch: LibraryImportBatch?
    @State private var presentedImportBatch: LibraryImportBatch?
    @State private var stagedImportBatch: LibraryImportBatch?
    @State private var importPresentationTask: Task<Void, Never>?
    @State private var isPreparingImports = false
    @State private var importProgress: LibraryImportProgress?

    init(folder: VideoFolder) {
        folderID = folder.id
        initialName = folder.name
    }

    private var folder: VideoFolder? { library.folder(with: folderID) }
    private var subfolders: [VideoFolder] { library.subfolders(in: folderID) }
    private var videos: [VideoItem] {
        library.videos(in: folderID).sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        List {
            if !subfolders.isEmpty {
                ForEach(subfolders) { sub in
                    NavigationLink {
                        FolderDetailView(folder: sub)
                            .environmentObject(library)
                    } label: {
                        FolderListRow(
                            folder: sub,
                            videoCount: library.videoCount(in: sub.id),
                            subfolderCount: library.subfolderCount(in: sub.id)
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            textEdit = TextEditRequest(kind: .renameFolder(sub))
                        } label: {
                            Label(L("重命名"), systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            pendingDelete = DeleteRequest(kind: .folder(sub))
                            showDeleteDialog = true
                        } label: {
                            Label(L("删除文件夹"), systemImage: "trash")
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: Theme.pagePadding, bottom: 4, trailing: Theme.pagePadding))
                    .listRowBackground(Color.clear)
                }
            }

            if videos.isEmpty && subfolders.isEmpty {
                emptyFolderState
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: Theme.pagePadding, bottom: 4, trailing: Theme.pagePadding))
                    .listRowBackground(Color.clear)
            } else {
                // V1.0.3：视频统一用列表 cell（缩略图 + 名称.mp4 + 大小 / 日期 / 时长）。
                ForEach(videos) { item in
                    SwipeDeleteRow(
                        id: item.id,
                        openRow: $openSwipeRow,
                        onDelete: {
                            pendingDelete = DeleteRequest(kind: .video(item))
                            showDeleteDialog = true
                        },
                        onTap: { route = .player(item) }
                    ) {
                        VideoListRow(item: item)
                            .contextMenu {
                                Button {
                                    route = .player(item)
                                } label: {
                                    Label(L("播放"), systemImage: "play.fill")
                                }
                                if showCut && !item.isAudio {
                                    Button {
                                        route = .editor(.library(item))
                                    } label: {
                                        Label(L("剪辑"), systemImage: "scissors")
                                    }
                                }
                                MediaSaveMenu(item: item) { toastMessage = $0 }
                                Button {
                                    moveTarget = item
                                } label: {
                                    Label(L("移动 / 移出文件夹"), systemImage: "folder")
                                }
                                Button {
                                    textEdit = TextEditRequest(kind: .renameVideo(item))
                                } label: {
                                    Label(L("重命名"), systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    pendingDelete = DeleteRequest(kind: .video(item))
                                    showDeleteDialog = true
                                } label: {
                                    Label(L("删除"), systemImage: "trash")
                                }
                            }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: Theme.pagePadding, bottom: 4, trailing: Theme.pagePadding))
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .padding(.top, 12)
        .background(Theme.canvas)
        .navigationTitle(folder?.name ?? initialName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // V6.9：与视频库首页一致——iOS 26 默认给按钮组套玻璃胶囊底，这里去掉。
            if #available(iOS 26.0, *) {
                folderToolbarItems.sharedBackgroundVisibility(.hidden)
            } else {
                folderToolbarItems
            }
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $photoItems,
            matching: .videos,
            photoLibrary: .shared()
        )
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [.movie, .video, .audio],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                showFilePicker = false
                prepareFileImport(urls)
            case .failure(let error):
                toastMessage = error.localizedDescription
            }
        }
        .overlay {
            if isPreparingImports {
                preparingImportOverlay
            } else if library.isImporting {
                importOverlay
            }
        }
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            showPhotoPicker = false
            preparePhotoImport(items)
        }
        .sheet(item: $pendingImportBatch, onDismiss: {
            // 取消 / 下滑关闭时清理暂存文件；已确认的批次由 startImport 负责清理。
            if let batch = presentedImportBatch, !batch.isConsumed {
                batch.cleanup()
            }
            presentedImportBatch = nil
            importProgress = nil
        }) { batch in
            LibraryImportConfirmationSheet(batch: batch, progress: $importProgress) { confirmedBatch in
                startImport(confirmedBatch)
            }
        }
        .toast($toastMessage)
        .onDisappear { cancelImportPresentation() }
        .sheet(item: $textEdit) { request in
            TextInputSheet(
                title: request.title,
                placeholder: request.placeholder,
                initialText: request.initialText,
                confirmTitle: request.confirmTitle
            ) { text in
                switch request.kind {
                case .renameVideo(let item):
                    library.renameVideo(item.id, to: text)
                case .renameFolder:
                    library.renameFolder(folderID, to: text)
                case .newFolder:
                    library.createFolder(named: text, parentID: request.parentID ?? folderID)
                }
                toastMessage = L("已保存")
            }
        }
        .sheet(item: $moveTarget) { item in
            MoveToFolderSheet(
                folders: library.folders,
                currentFolderID: item.folderID,
                pathProvider: { library.folderPath(for: $0) }
            ) { target in
                library.moveVideo(item.id, to: target)
                toastMessage = L("已移动")
            }
        }
        .fullScreenCover(item: $route) { route in
            switch route {
            case .player(let item):
                VideoPlayerView(item: item)
                    .environmentObject(library)
            case .editor(let source):
                VideoEditorView(source: source)
                    .environmentObject(library)
            }
        }
        .alert(
            pendingDelete?.title ?? L("确认删除"),
            isPresented: $showDeleteDialog
        ) {
            if case .folder = pendingDelete?.kind {
                Button(L("删除文件夹和其中的视频"), role: .destructive) {
                    afterDeleteAlert {
                        library.deleteFolder(folderID, deleteVideos: true)
                        dismiss()
                    }
                }
                Button(L("仅删除文件夹（视频留在未分类）"), role: .destructive) {
                    afterDeleteAlert {
                        library.deleteFolder(folderID, deleteVideos: false)
                        dismiss()
                    }
                }
            } else {
                Button(L("删除"), role: .destructive) {
                    guard case .video(let item) = pendingDelete?.kind else { return }
                    afterDeleteAlert {
                        library.deleteVideo(item.id)
                    }
                }
            }
            Button(L("取消"), role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.message ?? "")
        }
    }

    /// 等确认框收完再改数据，避免文件夹里的列表在弹框后面重排闪一下。
    private func afterDeleteAlert(_ action: @escaping () -> Void) {
        pendingDelete = nil
        showDeleteDialog = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    /// 文件夹内的右上角入口与 Library 首页完全一致：新建文件夹 + 添加文件菜单。
    @ToolbarContentBuilder
    private var folderToolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 5) {
                Button {
                    textEdit = TextEditRequest(kind: .newFolder, parentID: folderID)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 17.6, weight: .semibold))
                }
                .accessibilityLabel(L("在当前文件夹新建子文件夹"))

                Menu {
                    if config.allowsPhotoImport {
                        Button {
                            showPhotoPicker = true
                        } label: {
                            Label(L("从相册添加"), systemImage: "photo.on.rectangle")
                        }
                    }
                    if config.allowsFileImport {
                        Button {
                            showFilePicker = true
                        } label: {
                            Label(L("从文件添加"), systemImage: "folder.fill.badge.plus")
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17.6, weight: .semibold))
                }
                .accessibilityLabel(L("添加文件"))
            }
        }
    }

    private var emptyFolderState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.accent.opacity(0.85))

            Text(L("这是个空文件夹"))
                .font(.headline)

            Text(L("支持导入 MP4、MOV、M4V 视频及常见音频格式"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                if config.allowsPhotoImport {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label(L("从相册添加"), systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                if config.allowsFileImport {
                    Button {
                        showFilePicker = true
                    } label: {
                        Label(L("从文件添加"), systemImage: "folder.fill.badge.plus")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
    }

    // MARK: - 导入

    private var importOverlay: some View {
        VStack(spacing: 10) {
            ProgressView()
                .tint(Theme.accent)
            Text(L("正在导入…"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(22)
        .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var preparingImportOverlay: some View {
        importMask {
            VStack(spacing: 10) {
                ProgressView()
                    .tint(Theme.accent)
                Text(L("正在读取…"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
            }
            .padding(22)
            .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func importMask<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }

    private func preparePhotoImport(_ items: [PhotosPickerItem]) {
        photoItems = []
        isPreparingImports = true

        Task { @MainActor in
            var candidates: [LibraryImportCandidate] = []
            for (index, item) in items.enumerated() {
                do {
                    let pickedURL = try await VideoImporter.prepare(from: item)
                    let url = try VideoImporter.stageForImport(from: pickedURL)
                    VideoImporter.cleanTemporaryFile(at: pickedURL)
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                    candidates.append(
                        LibraryImportCandidate(
                            url: url,
                            title: L("相册视频 {1}", index + 1),
                            fileSize: size,
                            source: .photos
                        )
                    )
                } catch {
                    continue
                }
            }

            guard !candidates.isEmpty else {
                cancelImportPresentation()
                toastMessage = L("没有可导入的视频")
                return
            }
            presentImportBatch(
                LibraryImportBatch(
                    candidates: candidates,
                    temporaryURLs: candidates.map(\.url)
                )
            )
        }
    }

    private func prepareFileImport(_ urls: [URL]) {
        // 文件选择器完成回调仍处在 dismiss 过程中，先亮读取遮罩，
        // 再把确认页推迟到选择器真正收起之后。
        isPreparingImports = true
        var candidates: [LibraryImportCandidate] = []
        var scopedURLs: [URL] = []
        var seenPaths = Set<String>()
        let libraryRoot = VideoFileStore.shared.libraryRoot
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path

        for url in urls {
            let pathKey = url.standardizedFileURL.path
            guard seenPaths.insert(pathKey).inserted else { continue }

            let didStartScope = url.startAccessingSecurityScopedResource()
            if didStartScope { scopedURLs.append(url) }

            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true || values?.isRegularFile == false {
                if didStartScope {
                    url.stopAccessingSecurityScopedResource()
                    scopedURLs.removeLast()
                }
                continue
            }
            // iCloud / 第三方文件 Provider 偶尔拿不到 resourceValues，回退到 POSIX 属性，
            // 不因为元数据读取失败就把用户选中的文件丢掉。
            var fileSize = values?.fileSize
            if fileSize == nil,
               let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attributes[.size] as? NSNumber {
                fileSize = size.intValue
            }
            guard let fileSize, fileSize > 0 else {
                if didStartScope {
                    url.stopAccessingSecurityScopedResource()
                    scopedURLs.removeLast()
                }
                continue
            }

            let sourcePath = url.standardizedFileURL.resolvingSymlinksInPath().path
            if sourcePath == libraryRoot || sourcePath.hasPrefix(libraryRoot + "/") {
                // 已位于 App 视频库目录的文件不重复复制；首页负责补扫未索引文件。
                if didStartScope {
                    url.stopAccessingSecurityScopedResource()
                    scopedURLs.removeLast()
                }
                continue
            }

            let title = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension.lowercased()
            let alreadyImported = library.videos.contains { item in
                item.folderID == folderID
                    && item.title == title
                    && item.fileSize == Int64(fileSize)
                    && item.fileURL.pathExtension.lowercased() == ext
            }
            if alreadyImported {
                if didStartScope {
                    url.stopAccessingSecurityScopedResource()
                    scopedURLs.removeLast()
                }
                continue
            }

            do {
                let stagedURL = try VideoImporter.stageForImport(from: url)
                candidates.append(
                    LibraryImportCandidate(
                        url: stagedURL,
                        title: title,
                        fileSize: Int64(fileSize),
                        source: .files
                    )
                )
            } catch {
                continue
            }
        }

        guard !candidates.isEmpty else {
            cancelImportPresentation()
            for url in scopedURLs { url.stopAccessingSecurityScopedResource() }
            toastMessage = L("没有可导入的新文件")
            return
        }

        presentImportBatch(
            LibraryImportBatch(
                candidates: candidates,
                scopedURLs: scopedURLs,
                temporaryURLs: candidates.map(\.url)
            )
        )
    }

    /// 选择器收起需要可变的时间。固定延迟在不同设备上会偶发“sheet 被系统丢弃”，
    /// 这里先暂存批次，等相册 / 文件选择器确实收起后再弹确认页。
    private func presentImportBatch(_ batch: LibraryImportBatch) {
        stagedImportBatch?.cleanup()
        stagedImportBatch = batch
        isPreparingImports = true
        importPresentationTask?.cancel()
        importPresentationTask = Task { @MainActor in
            while showPhotoPicker || showFilePicker {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
            // 选择器收起后 SwiftUI 还要完成一轮转场，留一点余量。
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled, let staged = stagedImportBatch else { return }
            stagedImportBatch = nil
            isPreparingImports = false
            presentedImportBatch = staged
            pendingImportBatch = staged
        }
    }

    private func cancelImportPresentation() {
        importPresentationTask?.cancel()
        importPresentationTask = nil
        stagedImportBatch?.cleanup()
        stagedImportBatch = nil
        isPreparingImports = false
    }

    private func startImport(_ batch: LibraryImportBatch) {
        batch.consume()
        var progress = LibraryImportProgress(
            processed: 0,
            total: batch.candidates.count,
            succeeded: 0,
            failed: 0,
            currentTitle: batch.candidates.first?.title ?? ""
        )
        importProgress = progress

        Task { @MainActor in
            for candidate in batch.candidates {
                progress.currentTitle = candidate.title
                importProgress = progress

                do {
                    // 候选在选择完成时就复制进了 App 暂存目录，这里直接用，
                    // 不再二次拷贝，也不会因为选择器 / 安全作用域失效而读不到文件。
                    try await library.importVideo(
                        fromTempURL: candidate.url,
                        source: candidate.source,
                        folderID: folderID,
                        suggestedTitle: candidate.title
                    )
                    progress.succeeded += 1
                } catch {
                    progress.failed += 1
                    progress.failureMessage = error.localizedDescription
                }

                progress.processed += 1
                importProgress = progress
            }

            // 与首页一致：进度 100% 后额外完整展示 1 秒。
            try? await Task.sleep(nanoseconds: 1_000_000_000)

            if progress.failed == 0 {
                toastMessage = L("已导入 {1} 个文件", progress.succeeded)
            } else if progress.succeeded == 0 {
                toastMessage = L("文件导入失败")
            } else {
                toastMessage = L("已导入 {1} 个，{2} 个失败", progress.succeeded, progress.failed)
            }

            pendingImportBatch = nil
            batch.cleanup(force: true)
            try? await Task.sleep(nanoseconds: 250_000_000)
            importProgress = nil
        }
    }

}
