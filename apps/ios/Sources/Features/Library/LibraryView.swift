import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// Library 页：视频库。文件夹管理 + 导入（相册 / 文件）+ 搜索。
/// V1.0.4：固定为列表展示（去掉布局切换键与 All 按钮），统计卡改为
/// 视频总数 / 占用空间 / 总时长，点击进入全部视频页。
struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    /// Cut 被关掉就没有剪辑页，长按菜单不再给「剪辑」
    @AppStorage(TabPrefs.showCutKey) private var showCut = true
    private let config = AppConfig.current

    @State private var searchText = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var textEdit: TextEditRequest?
    @State private var moveTarget: VideoItem?
    @State private var route: LibraryRoute?
    @State private var pendingDelete: DeleteRequest?
    @State private var showDeleteDialog = false
    @State private var toastMessage: String?
    // 仅 Debug：`-openFirstFolder YES` 直接进第一个根文件夹，方便截图核对目录内工具栏。
    @State private var debugFolder: VideoFolder?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // V1.0.4：搜索时隐藏统计卡，只留结果列表。
                if searchText.isEmpty {
                    // V6.7.30：空目录也保留视频数量 / 占用空间 / 总时长卡片。
                    statsBar
                    if hasRootContent {
                        // 没有文件夹时不显示文件夹空态，视频直接排在最上面
                        if !library.rootFolders.isEmpty { folderSection }
                        if !rootVideos.isEmpty { rootVideoSection }
                    } else {
                        rootEmptyState
                    }
                } else {
                    searchResultsSection
                }
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(Theme.canvas)
        .navigationDestination(
            isPresented: Binding(
                get: { debugFolder != nil },
                set: { if !$0 { debugFolder = nil } }
            )
        ) {
            if let folder = debugFolder {
                FolderDetailView(folder: folder)
                    .environmentObject(library)
            }
        }
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: L("搜索视频名称"))
        .toolbar {
            // V6.9：iOS 26 会给整组工具栏按钮套一层玻璃胶囊底，这里去掉，
            // 两个图标直接浮在黑色导航栏上，和页面纯黑风格一致。
            if #available(iOS 26.0, *) {
                libraryToolbarItems.sharedBackgroundVisibility(.hidden)
            } else {
                libraryToolbarItems
            }
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $photoItem,
            matching: .videos,
            photoLibrary: .shared()
        )
        .onAppear {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "openFirstFolder"), debugFolder == nil {
                debugFolder = library.rootFolders.first
            }
            if UserDefaults.standard.bool(forKey: "openEmptyFolder") {
                let emptyRoot = library.rootFolders.first {
                    library.videos(in: $0.id).isEmpty && library.subfolders(in: $0.id).isEmpty
                }
                debugFolder = emptyRoot ?? library.rootFolders.first.flatMap {
                    library.subfolders(in: $0.id).first {
                        library.videos(in: $0.id).isEmpty && library.subfolders(in: $0.id).isEmpty
                    }
                }
            }
            if let keyword = UserDefaults.standard.string(forKey: "searchKeyword"), searchText.isEmpty {
                searchText = keyword
            }
            if UserDefaults.standard.bool(forKey: "openFirstVideo"),
               case .none = route,
               let first = library.videos.first {
                route = .player(first)
            }
            if UserDefaults.standard.bool(forKey: "openEditorFirst"),
               case .none = route,
               let first = library.videos.first {
                route = .editor(.library(first))
            }
            #endif
        }
        .toast($toastMessage)
        .overlay {
            if library.isImporting {
                importOverlay
            }
        }
        .onChange(of: photoItem) { item in
            guard let item else { return }
            Task { await importFromPhotos(item) }
        }
        .sheet(item: $textEdit) { request in
            TextInputSheet(
                title: request.title,
                placeholder: request.placeholder,
                initialText: request.initialText,
                confirmTitle: request.confirmTitle
            ) { text in
                applyTextEdit(request, text: text)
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
        .confirmationDialog(
            pendingDelete?.title ?? L("确认删除"),
            isPresented: $showDeleteDialog,
            titleVisibility: .visible
        ) {
            if case .folder = pendingDelete?.kind {
                Button(L("删除文件夹和其中的视频"), role: .destructive) {
                    if case .folder(let folder) = pendingDelete?.kind {
                        library.deleteFolder(folder.id, deleteVideos: true)
                        toastMessage = L("已删除文件夹及其视频")
                    }
                    pendingDelete = nil
                }
                Button(L("仅删除文件夹（视频留在未分类）"), role: .destructive) {
                    if case .folder(let folder) = pendingDelete?.kind {
                        library.deleteFolder(folder.id, deleteVideos: false)
                        toastMessage = L("文件夹已删除，视频已归入未分类")
                    }
                    pendingDelete = nil
                }
            } else {
                Button(L("删除视频"), role: .destructive) {
                    if case .video(let item) = pendingDelete?.kind {
                        library.deleteVideo(item.id)
                        toastMessage = L("视频已删除")
                    }
                    pendingDelete = nil
                }
            }
            Button(L("取消"), role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.message ?? "")
        }
    }

    /// 右上角两个入口：新建文件夹 + 从相册导入。
    /// V3.5：用 ToolbarItemGroup 让系统自己排布（曾经用 HStack + offset 硬挪，
    /// PhotosPicker 的固有尺寸不参与布局，真机上两个图标会互相挤压、错位）。
    /// 1.0.1：去掉图标上的加号角标，只保留纯文件夹 / 相册图标；
    /// 尺寸缩到原来的 80%（22 → 17.6），图标间距缩到原来的 60%（≈5pt）。
    @ToolbarContentBuilder
    private var libraryToolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 5) {
                Button {
                    textEdit = TextEditRequest(kind: .newFolder, parentID: nil)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 17.6, weight: .semibold))
                }
                .accessibilityLabel(L("在视频库根目录新建文件夹"))

                if config.allowsPhotoImport {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Image(systemName: "photo")
                            .font(.system(size: 17.6, weight: .semibold))
                    }
                    .accessibilityLabel(L("从相册导入"))
                }
            }
        }
    }

    private var hasRootContent: Bool {
        !library.rootFolders.isEmpty || !rootVideos.isEmpty
    }

    /// 根目录既没有文件夹也没有视频时，只显示这一条统一引导；任一项出现后自动消失
    private var rootEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.accent.opacity(0.85))
            Text(L("根目录是空的，点击右上角可以创建文件夹或者导入视频。"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
    }

    // MARK: - 统计

    /// V1.0.4：视频总数 / 占用空间 / 总时长；整块可点，进入「全部视频」列表。
    private var statsBar: some View {
        NavigationLink {
            AllVideosView()
                .environmentObject(library)
        } label: {
            HStack(spacing: 0) {
                StatItem(value: "\(library.videos.count)", title: L("视频"))
                Divider().frame(height: 26)
                StatItem(value: library.totalSize.fileSizeText, title: L("占用空间"))
                Divider().frame(height: 26)
                StatItem(value: library.totalDuration.listTimecode, title: L("总时长"))
            }
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.surface)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("查看全部视频"))
    }

    // MARK: - 文件夹

    private var folderSection: some View {
        // V6.7.28：根目录有内容后，像子文件夹一样直接列目录，不再显示「文件夹」section 标题。
        folderList
    }

    /// V2.0.1：文件夹的列表形式（默认）。V2.0.2：移除顶部的新建文件夹 Cell。
    private var folderList: some View {
        VStack(spacing: 8) {
            if library.rootFolders.isEmpty {
                // V3.4：根目录一个文件夹都没有时给个引导，指向上右角的新建按钮
                EmptyStateView(
                    symbol: "folder.badge.plus",
                    title: L("还没有文件夹"),
                    message: L("点击右上角，新建文件夹就会出现在这里。")
                )
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.surface)
                )
            }

            ForEach(library.rootFolders) { folder in
                NavigationLink {
                    FolderDetailView(folder: folder)
                        .environmentObject(library)
                } label: {
                    FolderListRow(
                        folder: folder,
                        videoCount: library.videoCount(in: folder.id),
                        subfolderCount: library.subfolderCount(in: folder.id)
                    )
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        textEdit = TextEditRequest(kind: .renameFolder(folder))
                    } label: {
                        Label(L("重命名"), systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        pendingDelete = DeleteRequest(kind: .folder(folder))
                        showDeleteDialog = true
                    } label: {
                        Label(L("删除文件夹"), systemImage: "trash")
                    }
                }
            }
        }
    }

    // MARK: - 根目录视频（V1.0.3）

    private var rootVideos: [VideoItem] { library.videos(in: nil) }

    /// 根目录下的视频：与文件夹同一套 cell 样式，单行展示。
    private var rootVideoSection: some View {
        // V6.7.28：与子文件夹内的文件一致，只列视频，不显示「视频」section 标题。
        LazyVStack(spacing: 8) {
            ForEach(rootVideos) { item in
                Button {
                    route = .player(item)
                } label: {
                    VideoListRow(item: item)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    videoContextMenu(for: item)
                }
            }
        }
    }

    // MARK: - 搜索结果

    private var searchResults: [VideoItem] {
        library.searchVideos(keyword: searchText)
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: L("搜索结果"),
                subtitle: L("{1} 个 · {2}", searchResults.count, searchResults.reduce(Int64(0)) { $0 + $1.fileSize }.fileSizeText)
            )

            if searchResults.isEmpty {
                EmptyStateView(
                    symbol: "magnifyingglass",
                    title: L("没有找到匹配的视频"),
                    message: L("换个关键词试试，或者清空搜索条件。")
                )
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.surface)
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(searchResults) { item in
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
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func videoContextMenu(for item: VideoItem) -> some View {
        Button {
            route = .player(item)
        } label: {
            Label(L("播放"), systemImage: "play.fill")
        }
        if showCut {
            Button {
                route = .editor(.library(item))
            } label: {
                Label(L("剪辑"), systemImage: "scissors")
            }
        }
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

    // MARK: - 导入

    private var importOverlay: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(L("正在导入…"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(22)
        .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func importFromPhotos(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        do {
            let url = try await VideoImporter.prepare(from: item)
            try await library.importVideo(fromTempURL: url, source: .photos)
            VideoImporter.cleanTemporaryFile(at: url)
            toastMessage = L("已导入视频库")
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    // MARK: - 文本编辑

    private func applyTextEdit(_ request: TextEditRequest, text: String) {
        switch request.kind {
        case .newFolder:
            library.createFolder(named: text, parentID: request.parentID)
            toastMessage = L("已创建文件夹「{1}」", text)
        case .renameVideo(let item):
            library.renameVideo(item.id, to: text)
            toastMessage = L("已重命名")
        case .renameFolder(let folder):
            library.renameFolder(folder.id, to: text)
            toastMessage = L("已重命名文件夹")
        }
    }
}
