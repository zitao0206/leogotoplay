import PhotosUI
import SwiftUI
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
    @State private var showAddMenu = false
    @State private var pushedSubfolder: VideoFolder?
    @State private var pendingImportBatch: LibraryImportBatch?
    @State private var importProgress: Double?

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
                    Button {
                        pushedSubfolder = sub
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
        .navigationDestination(isPresented: Binding(
            get: { pushedSubfolder != nil },
            set: { if !$0 { pushedSubfolder = nil } }
        )) {
            subfolderDestination
        }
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
        .overlay {
            if showAddMenu {
                LibraryAddDialog(
                    allowsPhotoImport: config.allowsPhotoImport,
                    onDismiss: { withAnimation(.easeOut(duration: 0.15)) { showAddMenu = false } },
                    onPick: chooseAdd
                )
            }
        }
        .overlay {
            if let batch = pendingImportBatch {
                PhotoImportDialog(
                    count: batch.candidates.count,
                    progress: importProgress,
                    onCancel: cancelPhotoImport,
                    onAdd: { startRawImport(batch) }
                )
            } else if library.isImporting {
                importOverlay
            }
        }
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            showPhotoPicker = false
            preparePhotoImport(items)
        }
        .toast($toastMessage)
        .onDisappear {
            pendingImportBatch?.cleanup()
            pendingImportBatch = nil
            importProgress = nil
        }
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
                case .renameFolder(let folder):
                    library.renameFolder(folder.id, to: text)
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
            if case .folder(let target) = pendingDelete?.kind {
                Button(L("删除文件夹和其中的视频"), role: .destructive) {
                    afterDeleteAlert {
                        library.deleteFolder(target.id, deleteVideos: true)
                        if target.id == folderID { dismiss() }
                        toastMessage = L("已删除文件夹及其视频")
                    }
                }
                Button(L("仅删除文件夹（视频留在未分类）"), role: .destructive) {
                    afterDeleteAlert {
                        library.deleteFolder(target.id, deleteVideos: false)
                        if target.id == folderID { dismiss() }
                        toastMessage = L("文件夹已删除，视频已归入未分类")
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

    /// 文件夹内只保留一个“添加”入口，与 Library 首页一致。
    @ToolbarContentBuilder
    private var folderToolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showAddMenu = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17.6, weight: .semibold))
                    .frame(width: 22, height: 22)
            }
            .accessibilityLabel(L("添加"))
        }
    }

    private var subfolderDestination: some View {
        Group {
            if let sub = pushedSubfolder {
                FolderDetailView(folder: sub)
                    .environmentObject(library)
            }
        }
    }

    private func chooseAdd(_ choice: LibraryAddChoice) {
        withAnimation(.easeOut(duration: 0.15)) { showAddMenu = false }
        // 等居中框收起后再弹命名框或相册选择器，避免两个弹层互相顶掉。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            switch choice {
            case .photoImport:
                showPhotoPicker = true
            case .newFolder:
                textEdit = TextEditRequest(kind: .newFolder, parentID: folderID)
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

    /// 与首页一致：先弹确认框，点“添加”后才导出、移动文件。
    private func preparePhotoImport(_ items: [PhotosPickerItem]) {
        photoItems = []
        let candidates = items.enumerated().map { index, item in
            LibraryImportCandidate(title: L("相册视频 {1}", index + 1), photoItem: item)
        }
        guard !candidates.isEmpty else {
            toastMessage = L("没有可导入的视频")
            return
        }
        pendingImportBatch = LibraryImportBatch(candidates: candidates)
        importProgress = nil
    }

    private func cancelPhotoImport() {
        pendingImportBatch?.cleanup()
        pendingImportBatch = nil
        importProgress = nil
    }

    private func startRawImport(_ batch: LibraryImportBatch) {
        importProgress = 0

        Task { @MainActor in
            let ticker = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    guard importProgress != nil else { return }
                    importProgress = min(0.9, (importProgress ?? 0) + 0.02)
                }
            }

            var succeeded = 0
            var failed = 0
            for candidate in batch.candidates {
                do {
                    let tempURL = try await VideoImporter.prepare(from: candidate.photoItem)
                    batch.registerTemporary(tempURL)
                    try library.importVideoWithoutMetadata(
                        fromTempURL: tempURL,
                        source: .photos,
                        folderID: folderID,
                        suggestedTitle: candidate.title
                    )
                    succeeded += 1
                } catch {
                    failed += 1
                }
            }

            ticker.cancel()
            importProgress = 1
            try? await Task.sleep(nanoseconds: 350_000_000)

            if failed > 0 {
                if succeeded == 0 {
                    toastMessage = L("文件导入失败")
                } else {
                    toastMessage = L("已导入 {1} 个，{2} 个失败", succeeded, failed)
                }
            }

            batch.cleanup()
            pendingImportBatch = nil
            importProgress = nil
            // 移动完成后再补封面与时长，不占导入进度。
            library.fillMissingVideoMetadata()
        }
    }

}
