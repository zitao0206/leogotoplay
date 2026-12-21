import AppKit
import PhotosUI
import SwiftUI
import LeogotoCoolKit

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

    @State var photoPickerItems: [PhotosPickerItem] = []
    @State var isImporting = false
    @State var toast: String?
    @State var toastToken = 0

    /// 视频区布局：宫格 / 列表（V3.1.15）
    @AppStorage("library.hideInfoCard") private var hideInfoCard = false
    @AppStorage("libraryVideoLayout") var videoLayout = "grid"
    /// 标题后是否显示真实文件扩展名（默认开）
    @AppStorage(MacLibraryDisplayPrefs.hidesExtensionsKey) var hidesFileExtensions = false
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

    /// 多选：⌘ / ⇧ 单击，选中一组后拖去文件夹
    @State var selectedVideoIDs: Set<UUID> = []
    /// 正被拖放悬停的文件夹行（画强调色描边）
    @State var dropTargetFolderID: UUID?
    /// 页面空白区的拖放悬停态
    @State var isPageDropTargeted = false
    /// 标题（根目录落点）的悬停态
    /// 文件夹行在页面坐标系里的位置，用来判定拖拽落点
    @State var folderFrames: [UUID: CGRect] = [:]

    var currentFolder: VideoFolder? { library.folder(with: openFolderID) }

    /// Library 里展示的名字：默认带真实扩展名，打开「隐藏文件扩展名」后回到纯标题。
    func displayName(for item: VideoItem) -> String {
        MacLibraryDisplayPrefs.displayName(for: item, hidesExtension: hidesFileExtensions)
    }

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
            .filter { displayName(for: $0).localizedCaseInsensitiveContains(keyword) }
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
                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.flexible, placement: .primaryAction)
                }
                ToolbarItem(placement: .primaryAction) {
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
                        PhotosPicker(selection: $photoPickerItems, matching: .videos) {
                            Label(T("从相册导入"), systemImage: "photo.on.rectangle")
                        }
                        .buttonStyle(MacAccentToolbarButtonStyle())
                        Button {
                            let urls = MacAlerts.chooseLibraryMediaFiles()
                            Task { await importFiles(urls) }
                        } label: {
                            Label(T("导入视频 / 音频"), systemImage: "plus")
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
            .onChange(of: openFolderID) { _ in
                selectedVideoIDs.removeAll()
                dropTargetFolderID = nil
            }
            .onChange(of: photoPickerItems) { newValue in
                guard !newValue.isEmpty else { return }
                Task { await importPhotos(newValue) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .macImportVideo)) { _ in
                let urls = MacAlerts.chooseLibraryMediaFiles()
                Task { await importFiles(urls) }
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
        // 内容不满一屏时也要把「整页」撑满视口：onDrop 只覆盖被修饰视图的实际尺寸，
        // 以前视频少、内容只有半屏高，屏幕下半部分落下去根本没有落点。
        GeometryReader { outer in
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header

                if openFolderID == nil {
                    // V6.7.29：根目录统一成一个「文件夹与视频」section；完全为空时只留统一提示。
                    // V6.7.30：空目录也保留视频数量 / 占用空间 / 总时长统计卡。
                    if !hideInfoCard { statsBar }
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
            .frame(maxWidth: .infinity,
                   minHeight: max(0, outer.size.height - MacTheme.pagePadding * 2),
                   alignment: .topLeading)
            .padding(MacTheme.pagePadding)
            .coordinateSpace(name: Self.pageSpace)
            .onPreferenceChange(FolderFramePreferenceKey.self) { frames in
                folderFrames = frames
            }
            // 整页只有一个拖放落点：只接收应用外文件。落在文件夹行就导进那个文件夹，落在空白处就用当前文件夹
            .onDrop(of: [.fileURL],
                    delegate: MacLibraryDropDelegate(
                        folderID: openFolderID,
                        isTargeted: $isPageDropTargeted,
                        hover: $dropTargetFolderID,
                        resolve: { point in
                            // DropInfo.location 相对的是 `.padding` 之前的内容区，要补回内边距
                            let p = CGPoint(x: point.x + MacTheme.pagePadding,
                                            y: point.y + MacTheme.pagePadding)
                            // 命中判定给一点余量：落在行的上下边缘也算落在这行
                            if let id = folderFrames.first(where: {
                                $0.value.insetBy(dx: -2, dy: -3).contains(p)
                            })?.key {
                                return id
                            }
                            // 进到子文件夹后，拖到标题那一带（第一行文件夹之上）＝ 导入根目录
                            if openFolderID != nil {
                                let top = folderFrames.values.map(\.minY).min() ?? 120
                                if p.y < top - 12 { return nil }
                            }
                            return openFolderID
                        }
                    ) { providers, folderID in
                        acceptLibraryDrop(providers, into: folderID)
                    })
            .overlay(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .strokeBorder(isPageDropTargeted && dropTargetFolderID == nil ? MacTheme.accent : Color.clear,
                              lineWidth: 1)
                .allowsHitTesting(false)
            )
        }
        }
    }

    static let pageSpace = "libraryPage"
}

/// 文件夹行在页面里的 frame（相对 `libraryPage` 坐标系）
struct FolderFramePreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}
