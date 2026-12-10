import SwiftUI
import LeogotoPlayCore

/// V2.0.1：全部视频页面，以列表形式展示视频库中的所有视频。
struct AllVideosView: View {
    @EnvironmentObject private var library: LibraryStore
    @AppStorage(TabPrefs.showCutKey) private var showCut = true

    @State private var sort: LibrarySort = .newest
    @State private var route: LibraryRoute?
    @State private var textEdit: TextEditRequest?
    @State private var moveTarget: VideoItem?
    @State private var pendingDelete: DeleteRequest?
    @State private var showDeleteDialog = false
    @State private var toastMessage: String?

    private var videos: [VideoItem] {
        switch sort {
        case .newest: return library.videos.sorted { $0.createdAt > $1.createdAt }
        case .oldest: return library.videos.sorted { $0.createdAt < $1.createdAt }
        case .name: return library.videos.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        case .size: return library.videos.sorted { $0.fileSize > $1.fileSize }
        }
    }

    var body: some View {
        // V6.13.6：换成 List，视频行才能用系统原生的左滑删除；行还是原来那张卡片，
        // 用 listRowInsets 还原 20pt 页边距和卡片之间 10pt 的间距。
        List {
            if videos.isEmpty {
                EmptyStateView(
                    symbol: "film.stack",
                    title: L("视频库还是空的"),
                    message: L("回到 List 页，点右上角「相册」图标导入第一个视频，或从文件导入。")
                )
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.surface)
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 12, leading: Theme.pagePadding, bottom: 12, trailing: Theme.pagePadding))
            } else {
                ForEach(videos) { item in
                    Button {
                        route = .player(item)
                    } label: {
                        VideoListRow(
                            item: item,
                            folderPath: item.folderID.map { library.folderPath(for: $0) }
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        videoContextMenu(for: item)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            presentDeleteAfterSwipe(DeleteRequest(kind: .video(item)))
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 5, leading: Theme.pagePadding, bottom: 5, trailing: Theme.pagePadding))
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .navigationTitle(L("全部视频"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(LibrarySort.allCases) { option in
                        Button {
                            sort = option
                        } label: {
                            if sort == option {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    Label(sort.title, systemImage: "arrow.up.arrow.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        .toast($toastMessage)
        .overlay {
            if library.isImporting {
                ProgressView()
            }
        }
        .sheet(item: $textEdit) { request in
            TextInputSheet(
                title: request.title,
                placeholder: request.placeholder,
                initialText: request.initialText,
                confirmTitle: request.confirmTitle
            ) { text in
                if case .renameVideo(let item) = request.kind {
                    library.renameVideo(item.id, to: text)
                    toastMessage = L("已重命名")
                }
            }
        }
        .sheet(item: $moveTarget) { item in
            MoveToFolderSheet(
                folders: library.folders,
                currentFolderID: item.folderID,
                pathProvider: { library.folderPath(for: $0) }
            ) { folderID in
                library.moveVideo(item.id, to: folderID)
                toastMessage = L("已移动到{1}", library.folder(with: folderID)?.name ?? L("未分类"))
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
            Button(L("删除"), role: .destructive) {
                guard case .video(let item) = pendingDelete?.kind else { return }
                afterDeleteAlert {
                    library.deleteVideo(item.id)
                    toastMessage = L("视频已删除")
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

    /// 等确认框收完再删，避免行和统计在弹框后面重排导致闪一下。
    private func afterDeleteAlert(_ action: @escaping () -> Void) {
        pendingDelete = nil
        showDeleteDialog = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    @ViewBuilder
    private func videoContextMenu(for item: VideoItem) -> some View {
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
            Label(L("移动到文件夹"), systemImage: "folder")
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
