import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// 文件夹详情：展示该文件夹下的视频，支持移动、重命名、删除。
struct FolderDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage(TabPrefs.showCutKey) private var showCut = true
    @Environment(\.dismiss) private var dismiss

    let folderID: UUID
    private let initialName: String

    @State private var textEdit: TextEditRequest?
    @State private var moveTarget: VideoItem?
    @State private var route: LibraryRoute?
    @State private var pendingDelete: DeleteRequest?
    @State private var showDeleteDialog = false
    @State private var toastMessage: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false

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
                EmptyStateView(
                    symbol: "folder",
                    title: L("这是个空文件夹")
                )
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.surface)
                )
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: Theme.pagePadding, bottom: 4, trailing: Theme.pagePadding))
                .listRowBackground(Color.clear)
            } else {
                // V1.0.3：视频统一用列表 cell（缩略图 + 名称.mp4 + 大小 / 日期 / 时长）。
                ForEach(videos) { item in
                    VideoListRow(item: item)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            route = .player(item)
                        }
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
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            presentDeleteAfterSwipe(DeleteRequest(kind: .video(item)))
                        } label: {
                            Image(systemName: "trash")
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
            selection: $photoItem,
            matching: .videos,
            photoLibrary: .shared()
        )
        .overlay {
            if library.isImporting {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(L("正在导入…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(22)
                .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .onChange(of: photoItem) { item in
            guard let item else { return }
            Task { await importFromPhotos(item) }
        }
        .toast($toastMessage)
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

    /// 左滑删除先等 List 收回那一行，再弹确认框，避免两个动画叠在一起闪一下。
    private func presentDeleteAfterSwipe(_ request: DeleteRequest) {
        // 不立刻改 @State：先让 List 把滑开的行收回、布局稳定，再一起弹确认框。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            pendingDelete = request
            showDeleteDialog = true
        }
    }

    /// 等确认框收完再改数据，避免文件夹里的列表在弹框后面重排闪一下。
    private func afterDeleteAlert(_ action: @escaping () -> Void) {
        pendingDelete = nil
        showDeleteDialog = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    /// 文件夹内的右上角入口；V3.5 起与视频库首页同款排布，1.0.1 起去掉加号角标、统一尺寸与间距。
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

                // 原来的文件夹操作菜单换成首页的「添加视频」，导入直接落到当前文件夹。
                if AppConfig.current.allowsPhotoImport {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Image(systemName: "photo")
                            .font(.system(size: 17.6, weight: .semibold))
                    }
                    .accessibilityLabel(L("从相册添加视频到当前文件夹"))
                }
            }
        }
    }

    private func importFromPhotos(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        do {
            let url = try await VideoImporter.prepare(from: item)
            try await library.importVideo(fromTempURL: url, source: .photos, folderID: folderID)
            VideoImporter.cleanTemporaryFile(at: url)
            toastMessage = L("已添加到「{1}」", folder?.name ?? initialName)
        } catch {
            toastMessage = error.localizedDescription
        }
    }

}
