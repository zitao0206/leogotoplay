import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// Library 页：视频库。文件夹管理 + 导入（相册 / 文件）+ 搜索。
/// V1.0.4：固定为列表展示（去掉布局切换键与 All 按钮），统计卡改为
/// 视频总数 / 占用空间 / 总时长，点击进入全部视频页。
struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.scenePhase) private var scenePhase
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
    // V6.13.6：列表改用 List（为了视频行的左滑删除），文件夹 / 全部视频改成手动 push。
    @State private var push: LibraryPush?

    /// 页内被推入的页面：文件夹详情 / 全部视频
    private enum LibraryPush {
        case folder(VideoFolder)
        case allVideos
    }

    var body: some View {
        // V6.13.6：视频 cell 需要系统原生的左滑删除（swipeActions 只在 List 里有效），
        // 所以整页从 ScrollView + LazyVStack 换成 List；行本身还是原来那张卡片，
        // 靠 listRowInsets 还原 20pt 页边距和卡片之间 8pt 的间距。
        List {
            if searchText.isEmpty {
                statsRow
                if hasRootContent {
                    if !library.rootFolders.isEmpty { folderRows }
                    if !rootVideos.isEmpty { rootVideoRows }
                } else {
                    rootEmptyStateRow
                }
            } else {
                searchResultRows
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .navigationDestination(
            isPresented: Binding(
                get: { push != nil },
                set: { if !$0 { push = nil } }
            )
        ) {
            switch push {
            case .folder(let folder):
                FolderDetailView(folder: folder)
                    .environmentObject(library)
            case .allVideos:
                AllVideosView()
                    .environmentObject(library)
            case .none:
                EmptyView()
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
            if UserDefaults.standard.bool(forKey: "openFirstFolder"), push == nil {
                if let folder = library.rootFolders.first { push = .folder(folder) }
            }
            if UserDefaults.standard.bool(forKey: "openEmptyFolder") {
                let emptyRoot = library.rootFolders.first {
                    library.videos(in: $0.id).isEmpty && library.subfolders(in: $0.id).isEmpty
                }
                if let folder = emptyRoot ?? library.rootFolders.first.flatMap({
                    library.subfolders(in: $0.id).first {
                        library.videos(in: $0.id).isEmpty && library.subfolders(in: $0.id).isEmpty
                    }
                }) {
                    push = .folder(folder)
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
               let first = library.videos.first(where: { !$0.isAudio }) {
                route = .editor(.library(first))
            }
            #endif
            scanExternalFiles()
        }
        // 用爱思助手 / 文件 App 往沙盒文档目录里放视频时 App 多半在后台，
        // 回到前台补扫一次，用户切回 Library 就能看到刚放进去的片子。
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            scanExternalFiles()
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
        .alert(
            pendingDelete?.title ?? L("确认删除"),
            isPresented: $showDeleteDialog
        ) {
            if case .folder = pendingDelete?.kind {
                Button(L("删除文件夹和其中的视频"), role: .destructive) {
                    guard case .folder(let folder) = pendingDelete?.kind else { return }
                    afterDeleteAlert {
                        library.deleteFolder(folder.id, deleteVideos: true)
                        toastMessage = L("已删除文件夹及其视频")
                    }
                }
                Button(L("仅删除文件夹（视频留在未分类）"), role: .destructive) {
                    guard case .folder(let folder) = pendingDelete?.kind else { return }
                    afterDeleteAlert {
                        library.deleteFolder(folder.id, deleteVideos: false)
                        toastMessage = L("文件夹已删除，视频已归入未分类")
                    }
                }
            } else {
                Button(L("删除"), role: .destructive) {
                    guard case .video(let item) = pendingDelete?.kind else { return }
                    afterDeleteAlert {
                        library.deleteVideo(item.id)
                        toastMessage = L("视频已删除")
                    }
                }
            }
            Button(L("取消"), role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.message ?? "")
        }
    }

    /// 左滑的删除按钮先让 List 把滑开的那一行收回去，再弹确认框：
    /// 两个动画挤在一起时，列表会在遮罩后面重排，看起来闪一下。
    private func presentDeleteAfterSwipe(_ request: DeleteRequest) {
        // 不立刻改 @State：先让 List 把滑开的行收回、布局稳定，再一起弹确认框。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            pendingDelete = request
            showDeleteDialog = true
        }
    }

    /// 等确认框收完再改数据。删除同时更新 List 行和顶部统计，
    /// 早于弹框转场会让列表在遮罩后面重排，收起时看起来闪一下。
    private func afterDeleteAlert(_ action: @escaping () -> Void) {
        pendingDelete = nil
        showDeleteDialog = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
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

    /// 卡片行统一的行内边距：左右 20pt 页边距，卡片上下各 4pt（相邻卡片之间就是 8pt）
    private func cardInsets(top: CGFloat = 4, bottom: CGFloat = 4) -> EdgeInsets {
        EdgeInsets(top: top, leading: Theme.pagePadding, bottom: bottom, trailing: Theme.pagePadding)
    }

    /// 根目录既没有文件夹也没有视频时，只显示这一条统一引导；任一项出现后自动消失
    private var rootEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.accent.opacity(0.85))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
    }

    private var rootEmptyStateRow: some View {
        rootEmptyState
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(cardInsets())
    }

    // MARK: - 统计

    /// V1.0.4：视频总数 / 占用空间 / 总时长；整块可点，进入「全部视频」列表。
    private var statsRow: some View {
        Button {
            push = .allVideos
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
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(cardInsets(top: 8, bottom: 12))
    }

    // MARK: - 文件夹

    /// V6.7.28：根目录有内容后，像子文件夹一样直接列目录，不再显示「文件夹」section 标题。
    /// V6.13.6：文件夹行保持原样——只有长按菜单，不给左滑删除。
    @ViewBuilder
    private var folderRows: some View {
        ForEach(library.rootFolders) { folder in
            Button {
                push = .folder(folder)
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
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(cardInsets())
        }
    }

    // MARK: - 根目录视频（V1.0.3）

    private var rootVideos: [VideoItem] { library.videos(in: nil) }

    /// 根目录下的视频：与文件夹同一套 cell 样式，单行展示；V6.13.6 起支持左滑删除。
    @ViewBuilder
    private var rootVideoRows: some View {
        ForEach(Array(rootVideos.enumerated()), id: \.element.id) { index, item in
            videoRow(item, folderPath: nil, isFirst: index == 0,
                     topInset: library.rootFolders.isEmpty ? 4 : 12)
        }
    }

    // MARK: - 搜索结果

    private var searchResults: [VideoItem] {
        library.searchVideos(keyword: searchText)
    }

    @ViewBuilder
    private var searchResultRows: some View {
        SectionHeader(
            title: L("搜索结果"),
            subtitle: L("{1} 个 · {2}", searchResults.count, searchResults.reduce(Int64(0)) { $0 + $1.fileSize }.fileSizeText)
        )
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 8, leading: Theme.pagePadding, bottom: 8, trailing: Theme.pagePadding))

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
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(cardInsets())
        } else {
            ForEach(searchResults) { item in
                videoRow(item, folderPath: item.folderID.map { library.folderPath(for: $0) },
                         isFirst: item.id == searchResults.first?.id, topInset: 4)
            }
        }
    }

    /// 视频行：点开播放 + 长按菜单 + 左滑删除（文件夹行没有这一项）
    private func videoRow(_ item: VideoItem, folderPath: String?, isFirst: Bool, topInset: CGFloat) -> some View {
        Button {
            route = .player(item)
        } label: {
            VideoListRow(item: item, folderPath: folderPath)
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
        .listRowInsets(cardInsets(top: isFirst ? topInset : 4))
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

    // MARK: - 外部文件（爱思助手 / 文件 App 写进沙盒的）

    /// 扫描根目录：正常就是沙盒 Documents；自动化测试可用 `LEOGOTO_SCAN_ROOT` 指到临时目录。
    private var externalScanRoot: URL {
        if let testRoot = ProcessInfo.processInfo.environment["LEOGOTO_SCAN_ROOT"], !testRoot.isEmpty {
            return URL(fileURLWithPath: testRoot, isDirectory: true)
        }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// 视频库只认 library.json 里的索引，外部拷进来的文件不会自己出现。
    /// 这里在进页面 / 回前台时扫一遍 Documents，把新视频收编进库（按目录名自动建文件夹）。
    private func scanExternalFiles() {
        let root = externalScanRoot
        Task {
            // 顺带清掉没人引用的缩略图 / 封面（剪辑草稿快照里的缩略图要留着）
            library.purgeOrphanedFiles(
                keepingThumbnails: EditorDraftStore.thumbnailNames(),
                minimumAge: 60
            )
            let imported = await library.importExternalVideos(root: root)
            guard imported > 0 else { return }
            toastMessage = L("已从文件导入 {1} 个视频", "\(imported)")
        }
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
