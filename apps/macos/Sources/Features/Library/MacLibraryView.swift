import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// macOS Library 页（原 List）：统计条 + 文件夹 + 视频网格，搜索/导入/新建文件夹/播放器齐备。
struct MacLibraryView: View {
    @EnvironmentObject private var library: LibraryStore

    @State private var openFolderID: UUID?
    @State private var searchText = ""
    /// 搜索页（独立页面，点顶栏放大镜进）
    @State private var showSearch = false
    @FocusState private var searchFieldFocused: Bool

    @State private var renameVideoTarget: VideoItem?
    @State private var renameFolderTarget: VideoFolder?
    @State private var moveVideoTarget: VideoItem?
    @State private var showNewFolder = false

    @State private var photoPickerItem: PhotosPickerItem?
    @State private var isImporting = false
    @State private var toast: String?
    @State private var toastToken = 0

    /// 视频区布局：宫格 / 列表（V3.1.15）
    @AppStorage("libraryVideoLayout") private var videoLayout = "grid"
    /// 长按视频弹出的操作面板
    @State private var actionVideo: VideoItem?
    @State private var showVideoActions = false
    /// 长按文件夹弹出的操作面板
    @State private var actionFolder: VideoFolder?
    @State private var showFolderActions = false
    /// 正在移动的文件夹
    @State private var moveFolderTarget: VideoFolder?
    /// 正在删除的文件夹（弹二选一确认）
    @State private var deleteFolderTarget: VideoFolder?

    private var currentFolder: VideoFolder? { library.folder(with: openFolderID) }

    private var displayedSize: String {
        displayedVideos.reduce(into: Int64(0)) { $0 += $1.fileSize }.fileSizeText
    }

    private var displayedVideos: [VideoItem] {
        library.videos(in: openFolderID)
    }

    /// 搜索页的结果：全库按标题匹配，文件夹里的也算
    private var searchResults: [VideoItem] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        return library.videos
            .filter { $0.title.localizedCaseInsensitiveContains(keyword) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        decorated
            .sheet(item: $renameVideoTarget) { item in
                MacRenameSheet(title: T("重命名视频"), currentName: item.title) { newName in
                    library.renameVideo(item.id, to: newName)
                }
            }
            .sheet(item: $renameFolderTarget) { folder in
                MacRenameSheet(title: T("重命名文件夹"), currentName: folder.name) { newName in
                    library.renameFolder(folder.id, to: newName)
                }
            }
            .sheet(item: $moveVideoTarget) { item in
                MacMoveSheet(folders: library.folders, currentFolderID: item.folderID) { folderID in
                    library.moveVideo(item.id, to: folderID)
                }
            }
            .sheet(item: $moveFolderTarget) { folder in
                MacMoveSheet(
                    folders: library.folders.filter { $0.id != folder.id },
                    currentFolderID: folder.parentID,
                    rootTitle: T("根目录"),
                    title: T("移动文件夹")
                ) { parentID in
                    library.moveFolder(folder.id, to: parentID)
                    showToast(T("已移动文件夹「{1}」", folder.name))
                }
            }
            .sheet(item: $deleteFolderTarget) { folder in
                MacFolderDeleteSheet(
                    folder: folder,
                    videoCount: library.videoCount(in: folder.id)
                ) {
                    library.deleteFolder(folder.id, deleteVideos: true)
                    showToast(T("已删除文件夹「{1}」及其中的视频", folder.name))
                } onKeepVideos: {
                    library.deleteFolder(folder.id, deleteVideos: false)
                    showToast(T("已删除文件夹「{1}」，视频已移到根目录", folder.name))
                }
            }
            .sheet(isPresented: $showNewFolder) {
                MacNewFolderSheet { name in
                    // 在子文件夹里新建 → 建在当前文件夹下；首页新建 → 建在根目录
                    _ = library.createFolder(named: name, parentID: openFolderID)
                    showToast(T("已创建文件夹「{1}」", name))
                }
            }
            .overlay { videoActionsPanel }
            .overlay { folderActionsPanel }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.callout)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.8), in: Capsule())
                        .padding(.bottom, 20)
                }
            }
    }

    /// 页面主体 + 工具栏 / 搜索 / 导入事件（拆出来单纯是为了让类型推断能过）
    private var decorated: some View {
        content
            .background(MacTheme.canvas)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    // 右侧与内容区的 pagePadding 对齐，整组因此左移（V3.1.24）
                    HStack(spacing: 8) {
                    if isImporting {
                        ProgressView().controlSize(.small)
                    }
                    Button {
                        openSearch()
                    } label: {
                        Label(T("搜索"), systemImage: "magnifyingglass")
                    }
                    .help(T("搜索视频库视频"))
                    PhotosPicker(selection: $photoPickerItem, matching: .videos) {
                        Label(T("从相册导入"), systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(MacAccentToolbarButtonStyle())
                    Button {
                        if let url = MacAlerts.chooseVideoFile() {
                            Task { await importFile(url) }
                        }
                    } label: {
                        Label(T("导入视频"), systemImage: "plus")
                    }
                    .buttonStyle(MacAccentToolbarButtonStyle())
                    Button {
                        showNewFolder = true
                    } label: {
                        Label(T("新建文件夹"), systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(MacAccentToolbarButtonStyle())
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.trailing, 11.5)
                }
            }
            .onExitCommand { if showSearch { closeSearch() } }
            .onChange(of: photoPickerItem) { newValue in
                guard let newValue else { return }
                Task { await importPhoto(newValue) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .macImportVideo)) { _ in
                if let url = MacAlerts.chooseVideoFile() {
                    Task { await importFile(url) }
                }
            }
    }

    private var content: some View {
        Group {
            if showSearch {
                searchPage
            } else {
                libraryPage
            }
        }
    }

    private var libraryPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header

                if openFolderID == nil {
                    // V6.7.29：根目录统一成一个「文件夹与视频」section；完全为空时只留统一提示。
                    // V6.7.30：空目录也保留视频数量 / 占用空间 / 总时长统计卡。
                    statsBar
                    if hasRootContent {
                        rootSection
                    } else {
                        rootEmptyPage
                    }
                } else {
                    if !(library.subfolders(in: openFolderID).isEmpty) {
                        subfolderSection
                    }
                    videoSection
                }
            }
            .padding(MacTheme.pagePadding)
        }
    }

    // MARK: - 搜索页

    private func openSearch() {
        searchText = ""
        showSearch = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { searchFieldFocused = true }
    }

    private func closeSearch() {
        showSearch = false
        searchText = ""
        searchFieldFocused = false
    }

    private var searchPage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    closeSearch()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .help(T("返回视频库"))

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.5))
                    TextField(T("搜索视频标题"), text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($searchFieldFocused)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                            searchFieldFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.white.opacity(0.45))
                        .help(T("清空"))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
                .frame(maxWidth: 420)

                Spacer()

                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(T("{1} 个结果", searchResults.count))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.5))
                }
            }
            .padding(.horizontal, MacTheme.pagePadding)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Divider().overlay(Color.white.opacity(0.08))

            ScrollView {
                searchResultsBody
                    .padding(MacTheme.pagePadding)
            }
        }
    }

    @ViewBuilder
    private var searchResultsBody: some View {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if keyword.isEmpty {
            MacEmptyStateView(
                symbol: "text.magnifyingglass",
                title: T("搜索视频库里的视频"),
                message: T("输入片名关键词即可，文件夹里的视频也能搜到。")
            )
            .frame(height: 320)
        } else if searchResults.isEmpty {
            MacEmptyStateView(
                symbol: "magnifyingglass",
                title: T("没有找到匹配的视频"),
                message: T("没有标题包含「{1}」的视频，换个关键词或检查拼写。", keyword)
            )
            .frame(height: 320)
        } else {
            VStack(spacing: 8) {
                ForEach(searchResults) { item in
                    searchResultRow(item)
                }
            }
        }
    }

    private func searchResultRow(_ item: VideoItem) -> some View {
        let folderName = item.folderID.flatMap { library.folder(with: $0)?.name } ?? T("根目录")
        let meta = "\(folderName) · \(item.fileSize.fileSizeText) · \(item.duration.timecode)"
        return Button {
            play(item)
        } label: {
            HStack(spacing: 12) {
                MacThumbnailView(thumbnailName: item.thumbnailName, cornerRadius: 8)
                    .frame(width: 44, height: 44)
                    .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(meta)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "play.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.white.opacity(0.35))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                    .fill(MacTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(T("单击播放"))
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 12) {
            if openFolderID != nil {
                Button {
                    openFolderID = nil
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .help(T("返回视频库"))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(currentFolder?.name ?? "Library")
                    .font(.title2.weight(.semibold))
                // 文件位置只在首页（未进入子文件夹）显示
                if openFolderID == nil {
                    HStack(spacing: 6) {
                        Text(T("文件位置：{1}", VideoFileStore.shared.mediaDirectory.path))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Button {
                            copyStoragePath()
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help(T("复制文件夹路径"))
                    }
                } else {
                    Text(T("{1} 个视频 · {2}", displayedVideos.count, displayedSize))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    // MARK: - 统计条（视频 / 占用空间 / 总时长，参考 iOS）

    private var statsBar: some View {
        HStack(spacing: 0) {
            statItem(value: "\(library.videos.count)", title: T("视频"))
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 26)
            statItem(value: library.totalSize.fileSizeText, title: T("占用空间"))
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 26)
            statItem(value: library.totalDuration.listTimecode, title: T("总时长"))
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .fill(MacTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    private func statItem(value: String, title: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 根目录（文件夹与视频共用一个 section）

    private var hasRootContent: Bool {
        !library.subfolders(in: nil).isEmpty || !displayedVideos.isEmpty
    }

    private var rootSectionHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(T("文件夹与视频"))
                .font(.system(size: 17, weight: .semibold))
            if hasRootContent {
                Text(T("{1} 个文件夹 · {2} 个视频", library.subfolders(in: nil).count, displayedVideos.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !displayedVideos.isEmpty {
                Picker(T("布局"), selection: $videoLayout) {
                    Image(systemName: "square.grid.2x2").tag("grid")
                    Image(systemName: "list.bullet").tag("list")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 88)
                .help(T("切换宫格 / 列表"))
            }
            Button(T("新建")) { showNewFolder = true }
                .buttonStyle(.link)
        }
    }

    private var rootSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            rootSectionHeader

            if !library.subfolders(in: nil).isEmpty {
                rootFolderRows
            }

            if !displayedVideos.isEmpty {
                videoContent
            }
        }
    }

    private var rootFolderRows: some View {
        VStack(spacing: 8) {
            ForEach(library.subfolders(in: nil)) { folder in
                MacFolderRow(
                    folder: folder,
                    videoCount: library.videoCount(in: folder.id),
                    subfolderCount: library.subfolderCount(in: folder.id),
                    onOpen: { openFolderID = folder.id },
                    onLongPress: { showFolderActionsPanel(for: folder) }
                )
                .contextMenu {
                    Button(T("打开")) { openFolderID = folder.id }
                    Button(T("重命名")) { renameFolderTarget = folder }
                    Divider()
                    Button(T("删除…")) { deleteFolderTarget = folder }
                }
            }
        }
    }

    private var rootEmptyPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            rootSectionHeader
            MacEmptyStateView(
                symbol: "folder",
                title: T("当前目录是空的"),
                message: T("点击右上角可以创建文件夹或者导入视频。")
            )
            .frame(height: 300)
            .background(
                RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                    .fill(MacTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
            )
        }
    }

    // MARK: - 子文件夹（进入文件夹后展示它自己的下级文件夹）

    private var subfolderSection: some View {
        let children = library.subfolders(in: openFolderID)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(T("文件夹")).font(.system(size: 17, weight: .semibold))
                Text(T("{1} 个文件夹", children.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(T("新建")) { showNewFolder = true }
                    .buttonStyle(.link)
            }

            if children.isEmpty {
                Button {
                    showNewFolder = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.plus").foregroundStyle(MacTheme.accent)
                        Text(T("在当前文件夹下新建一个子文件夹"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 8) {
                    ForEach(children) { folder in
                        MacFolderRow(
                            folder: folder,
                            videoCount: library.videoCount(in: folder.id),
                            subfolderCount: library.subfolderCount(in: folder.id),
                            onOpen: { openFolderID = folder.id },
                            onLongPress: { showFolderActionsPanel(for: folder) }
                        )
                        .contextMenu {
                            Button(T("打开")) { openFolderID = folder.id }
                            Button(T("重命名")) { renameFolderTarget = folder }
                            Divider()
                            Button(T("删除…")) { deleteFolderTarget = folder }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 视频

    private var videoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(T("视频"))
                    .font(.system(size: 17, weight: .semibold))
                if !displayedVideos.isEmpty {
                    Text(T("{1} 个 · {2}", displayedVideos.count, displayedSize))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !displayedVideos.isEmpty {
                    Picker(T("布局"), selection: $videoLayout) {
                        Image(systemName: "square.grid.2x2").tag("grid")
                        Image(systemName: "list.bullet").tag("list")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 88)
                    .help(T("切换宫格 / 列表"))
                }
            }

            videoContent
        }
    }

    @ViewBuilder
    private var videoContent: some View {
            if displayedVideos.isEmpty {
                MacEmptyStateView(
                    symbol: "film.stack",
                    title: openFolderID == nil ? T("还没有视频") : T("这个文件夹还是空的"),
                    message: T("支持从本地文件、系统相册导入；导入后即可播放、剪辑、分文件夹管理。"),
                    actionTitle: T("从本地导入"),
                    action: {
                        if let url = MacAlerts.chooseVideoFile() {
                            Task { await importFile(url) }
                        }
                    }
                )
                .frame(height: 320)
            } else if videoLayout == "list" {
                VStack(spacing: 8) {
                    ForEach(displayedVideos) { item in
                        MacVideoRow(
                            item: item,
                            onPlay: { play(item) },
                            onLongPress: { showActions(for: item) }
                        ) {
                            videoMenuActions(for: item)
                        }
                    }
                }
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 130, maximum: 168), spacing: 10)],
                    alignment: .leading,
                    spacing: 10
                ) {
                    ForEach(displayedVideos) { item in
                        MacVideoCard(
                            item: item,
                            onPlay: { play(item) },
                            onLongPress: { showActions(for: item) }
                        ) {
                            videoMenuActions(for: item)
                        }
                    }
                }
            }
    }

    // MARK: - 视频操作（长按弹框 / 右键菜单共用一套）

    private func play(_ item: VideoItem) {
        MacPlayerWindowManager.shared.open(item: item, library: library)
    }

    private func showFolderActionsPanel(for folder: VideoFolder) {
        actionFolder = folder
        showFolderActions = true
    }

    private func dismissFolderActions() {
        showFolderActions = false
    }

    /// 长按 / 右键文件夹弹出的三项操作面板
    @ViewBuilder
    private var folderActionsPanel: some View {
        if showFolderActions, let folder = actionFolder {
            ZStack {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { dismissFolderActions() }

                VStack(spacing: 0) {
                    Text(folder.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                    Divider().overlay(Color.white.opacity(0.08))

                    MacActionPanelRow(title: T("重命名"), systemImage: "pencil") {
                        dismissFolderActions()
                        renameFolderTarget = folder
                    }
                    MacActionPanelRow(title: T("移动"), systemImage: "folder") {
                        dismissFolderActions()
                        moveFolderTarget = folder
                    }
                    MacActionPanelRow(title: T("删除"), systemImage: "trash", isDestructive: true) {
                        dismissFolderActions()
                        deleteFolderTarget = folder
                    }
                }
                .frame(width: 268)
                .background(MacTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        }
    }

    private func showActions(for item: VideoItem) {
        actionVideo = item
        showVideoActions = true
    }

    private func dismissActions() {
        showVideoActions = false
    }

    private func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            // 用自增 token 判定，避免「同一句文案连续弹两次」时先到的计时器把新提示提前抹掉
            if toastToken == token { toast = nil }
        }
    }

    /// 复制视频库视频文件夹路径到剪贴板
    private func copyStoragePath() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(VideoFileStore.shared.mediaDirectory.path, forType: .string)
        showToast(T("路径已复制"))
    }

    /// 长按 / 右键弹出的四项操作面板
    @ViewBuilder
    private var videoActionsPanel: some View {
        if showVideoActions, let item = actionVideo {
            ZStack {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { dismissActions() }

                VStack(spacing: 0) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                    Divider().overlay(Color.white.opacity(0.08))

                    MacActionPanelRow(title: T("播放"), systemImage: "play.fill") {
                        dismissActions()
                        play(item)
                    }
                    MacActionPanelRow(title: T("重命名"), systemImage: "pencil") {
                        dismissActions()
                        renameVideoTarget = item
                    }
                    MacActionPanelRow(title: T("移动到文件夹"), systemImage: "folder") {
                        dismissActions()
                        moveVideoTarget = item
                    }
                    MacActionPanelRow(title: T("删除"), systemImage: "trash", isDestructive: true) {
                        dismissActions()
                        confirmDelete(item)
                    }
                }
                .frame(width: 268)
                .background(MacTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func videoMenuActions(for item: VideoItem) -> some View {
        Button(T("播放")) { play(item) }
        Button(T("重命名")) { renameVideoTarget = item }
        Button(T("删除"), role: .destructive) { confirmDelete(item) }
        Button(T("移动到文件夹")) { moveVideoTarget = item }
    }

    private func confirmDelete(_ item: VideoItem) {
        guard MacAlerts.confirmDelete(
            title: T("删除「{1}」？", item.title),
            message: T("视频文件会从视频库中移除，且不可恢复。")
        ) else { return }
        library.deleteVideo(item.id)
    }

    // MARK: - 导入

    private func importFile(_ url: URL) async {
        isImporting = true
        defer { isImporting = false }
        do {
            let temp = try VideoImporter.prepare(from: url)
            try await importTemp(temp, source: .files, suggestedTitle: url.deletingPathExtension().lastPathComponent)
        } catch {
            library.lastErrorMessage = error.localizedDescription
            toast = error.localizedDescription
        }
    }

    private func importPhoto(_ pickerItem: PhotosPickerItem) async {
        isImporting = true
        defer { isImporting = false }
        do {
            let temp = try await VideoImporter.prepare(from: pickerItem)
            try await importTemp(temp, source: .photos, suggestedTitle: nil)
        } catch {
            toast = error.localizedDescription
        }
        photoPickerItem = nil
    }

    private func importTemp(_ temp: URL, source: VideoSource, suggestedTitle: String?) async throws {
        let item = try await library.importVideo(
            fromTempURL: temp,
            source: source,
            folderID: openFolderID,
            suggestedTitle: suggestedTitle
        )
        VideoImporter.cleanTemporaryFile(at: temp)
        showToast(T("已导入「{1}」", item.title))
    }
}

/// 操作面板里的一行按钮（自带 hover 高亮）
private struct MacActionPanelRow: View {
    let title: String
    let systemImage: String
    var isDestructive = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 14))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isDestructive ? Color.red : Color.white)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .contentShape(Rectangle())
            .background(Color.white.opacity(hovering ? 0.08 : 0))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// 工具栏按钮：App 主题色描边 + 半透明填充，hover / 按下变亮
private struct MacAccentToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.20 : 0.12))
            )
            .contentShape(Capsule(style: .continuous))
    }
}
