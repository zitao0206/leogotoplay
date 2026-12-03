import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// macOS Library 页（原 List）：统计条 + 文件夹 + 视频网格，搜索/导入/新建文件夹/播放器齐备。
struct MacLibraryView: View {
    @EnvironmentObject var library: LibraryStore

    @State var openFolderID: UUID?
    @State var searchText = ""
    /// 搜索页（独立页面，点顶栏放大镜进）
    @State var showSearch = false
    @FocusState var searchFieldFocused: Bool

    @State var renameVideoTarget: VideoItem?
    @State var renameFolderTarget: VideoFolder?
    @State var moveVideoTarget: VideoItem?
    @State var showNewFolder = false

    @State var photoPickerItem: PhotosPickerItem?
    @State var isImporting = false
    @State var toast: String?
    @State var toastToken = 0

    /// 视频区布局：宫格 / 列表（V3.1.15）
    @AppStorage("libraryVideoLayout") var videoLayout = "grid"
    /// 长按视频弹出的操作面板
    @State var actionVideo: VideoItem?
    @State var showVideoActions = false
    /// 长按文件夹弹出的操作面板
    @State var actionFolder: VideoFolder?
    @State var showFolderActions = false
    /// 正在移动的文件夹
    @State var moveFolderTarget: VideoFolder?
    /// 正在删除的文件夹（弹二选一确认）
    @State var deleteFolderTarget: VideoFolder?

    var currentFolder: VideoFolder? { library.folder(with: openFolderID) }

    var displayedSize: String {
        displayedVideos.reduce(into: Int64(0)) { $0 += $1.fileSize }.fileSizeText
    }

    var displayedVideos: [VideoItem] {
        library.videos(in: openFolderID)
    }

    /// 搜索页的结果：全库按标题匹配，文件夹里的也算
    var searchResults: [VideoItem] {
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
    var decorated: some View {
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

    var content: some View {
        Group {
            if showSearch {
                searchPage
            } else {
                libraryPage
            }
        }
    }

    var libraryPage: some View {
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
}
