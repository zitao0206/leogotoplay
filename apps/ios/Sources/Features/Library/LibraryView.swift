import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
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
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var pendingImportBatch: LibraryImportBatch?
    @State private var presentedImportBatch: LibraryImportBatch?
    @State private var stagedImportBatch: LibraryImportBatch?
    @State private var importPresentationTask: Task<Void, Never>?
    @State private var isPreparingImports = false
    @State private var importProgress: LibraryImportProgress?
    @State private var textEdit: TextEditRequest?
    @State private var moveTarget: VideoItem?
    @State private var route: LibraryRoute?
    @State private var pendingDelete: DeleteRequest?
    @State private var showDeleteDialog = false
    /// 当前滑开的视频行；同一时间只允许一行露出删除按钮
    @State private var openSwipeRow: UUID?
    @State private var toastMessage: String?
    // V6.13.6：列表改用 List，文件夹 / 全部视频改成手动 push。
    @State private var push: LibraryPush?

    /// 页内被推入的页面：文件夹详情 / 全部视频
    private enum LibraryPush {
        case folder(VideoFolder)
        case allVideos
    }

    var body: some View {
        // V6.13.6：整页从 ScrollView + LazyVStack 换成 List；行本身还是原来那张卡片，
        // 靠 listRowInsets 还原 20pt 页边距和卡片之间 8pt 的间距。
        // 左滑删除用自定义 SwipeDeleteRow：点删除按钮时列表不能有任何收回动画。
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
        .onDisappear { cancelImportPresentation() }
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

    /// 等确认框收完再改数据。删除同时更新 List 行和顶部统计，
    /// 早于弹框转场会让列表在遮罩后面重排，收起时看起来闪一下。
    private func afterDeleteAlert(_ action: @escaping () -> Void) {
        pendingDelete = nil
        showDeleteDialog = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    /// 右上角两个入口：新建文件夹 + 添加视频菜单。
    /// 相册与文件统一收进「＋」菜单，避免第三个图标挤压导航栏，也方便后续扩展导入来源。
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

            Text(L("还没有视频"))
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
        SwipeDeleteRow(
            id: item.id,
            openRow: $openSwipeRow,
            onDelete: {
                pendingDelete = DeleteRequest(kind: .video(item))
                showDeleteDialog = true
            },
            onTap: { route = .player(item) }
        ) {
            VideoListRow(item: item, folderPath: folderPath)
                .contextMenu {
                    videoContextMenu(for: item)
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
        var shouldRescanLibrary = false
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
                // 文件已经位于 App 的视频库目录：只补扫索引，绝不复制成第二份。
                shouldRescanLibrary = true
                if didStartScope {
                    url.stopAccessingSecurityScopedResource()
                    scopedURLs.removeLast()
                }
                continue
            }

            let title = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension.lowercased()
            let alreadyImported = library.videos.contains { item in
                item.folderID == nil
                    && item.title == title
                    && item.fileSize == Int64(fileSize)
                    && item.fileURL.pathExtension.lowercased() == ext
            }
            if alreadyImported {
                // 同一个外部文件重复选择时也跳过，避免每次导入都多出一份。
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
            if shouldRescanLibrary {
                scanExternalFiles()
            } else {
                toastMessage = L("没有可导入的新文件")
            }
            return
        }

        if shouldRescanLibrary { scanExternalFiles() }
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

            // 进度到 100% 后至少完整展示 1 秒，避免极短视频导入时一闪而过。
            try? await Task.sleep(nanoseconds: 1_000_000_000)

            if progress.failed == 0 {
                toastMessage = L("已导入 {1} 个文件", progress.succeeded)
            } else if progress.succeeded == 0 {
                toastMessage = L("文件导入失败")
            } else {
                toastMessage = L("已导入 {1} 个，{2} 个失败", progress.succeeded, progress.failed)
            }

            // 进度展示在确认页内部，不再依赖页面遮罩的层级与时序。
            pendingImportBatch = nil
            batch.cleanup(force: true)
            try? await Task.sleep(nanoseconds: 250_000_000)
            importProgress = nil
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
