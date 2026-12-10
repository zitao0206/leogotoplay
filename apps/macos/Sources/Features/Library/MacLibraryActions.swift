import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

extension MacLibraryView {
    // MARK: - 视频操作（长按弹框 / 右键菜单共用一套）

    func play(_ item: VideoItem) {
        MacPlayerWindowManager.shared.open(item: item, library: library)
    }

    /// 长按 / 右键「编辑」：直接把这条视频送进剪辑页。
    /// 同一个文件已经有项目就复用现场，没有就新建一个——关掉窗口后它就在「最近编辑」里。
    func edit(_ item: VideoItem) {
        MacEditorWindowManager.shared.open(
            source: MacEditorSource(url: item.fileURL, title: item.title, libraryVideoID: item.id, duration: item.duration),
            library: library
        )
    }

    func showFolderActionsPanel(for folder: VideoFolder) {
        actionFolder = folder
        showFolderActions = true
    }

    /// ⌘ / ⇧ 单击：加入或移出多选
    func toggleSelection(_ item: VideoItem) {
        if selectedVideoIDs.contains(item.id) {
            selectedVideoIDs.remove(item.id)
        } else {
            selectedVideoIDs.insert(item.id)
        }
    }

    func dismissFolderActions() {
        showFolderActions = false
    }

    /// 长按 / 右键文件夹弹出的三项操作面板
    @ViewBuilder
    var folderActionsPanel: some View {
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

    func showActions(for item: VideoItem) {
        actionVideo = item
        showVideoActions = true
    }

    func dismissActions() {
        showVideoActions = false
    }

    /// 把库里的原始音视频复制到用户选择的本地位置。
    func saveAs(_ item: VideoItem) {
        let source = item.fileURL
        let ext = source.pathExtension
        guard let destination = MacAlerts.chooseSaveMediaURL(
            suggestedName: item.displayNameWithExtension,
            fileExtension: ext
        ) else { return }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: source, to: destination)
            showToast(T("已另存为「{1}」", destination.lastPathComponent))
        } catch {
            MacAlerts.info(
                title: T("另存为…"),
                message: T("保存失败：{1}", error.localizedDescription)
            )
        }
    }

    func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            // 用自增 token 判定，避免「同一句文案连续弹两次」时先到的计时器把新提示提前抹掉
            if toastToken == token { toast = nil }
        }
    }

    /// 视频文件夹在界面上的写法：`~/Movies/LeoCool`，比完整 home 路径短一截
    /// 视频实际所在的目录（容器内 `Data/Media/Library`），缩成 `~/…` 便于阅读与复制
    static var storagePathDisplay: String {
        // 沙盒里 `NSHomeDirectory()` 是容器 Data，`abbreviatingWithTildeInPath` 会缩成
        // 「~/Media/Library」，看起来像用户主目录，所以按真实 home 自己缩
        let path = VideoFileStore.shared.mediaDirectory.path
        let home = VideoFileStore.realHomeDirectory().path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    /// 复制视频库视频文件夹路径到剪贴板
    func copyStoragePath() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(Self.storagePathDisplay, forType: .string)
        showToast(T("路径已复制"))
    }

    /// 长按 / 右键弹出的四项操作面板
    @ViewBuilder
    var videoActionsPanel: some View {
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
                    MacActionPanelRow(title: T("编辑"), systemImage: "scissors") {
                        dismissActions()
                        edit(item)
                    }
                    MacActionPanelRow(title: T("重命名"), systemImage: "pencil") {
                        dismissActions()
                        renameVideoTarget = item
                    }
                    MacActionPanelRow(title: T("移动到文件夹"), systemImage: "folder") {
                        dismissActions()
                        moveVideoTarget = item
                    }
                    if item.isAudio {
                        MacActionPanelRow(title: T("另存为…"), systemImage: "square.and.arrow.down") {
                            dismissActions()
                            saveAs(item)
                        }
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
    func videoMenuActions(for item: VideoItem) -> some View {
        Button(T("播放")) { play(item) }
        Button(T("编辑")) { edit(item) }
        Button(T("重命名")) { renameVideoTarget = item }
        Button(T("删除"), role: .destructive) { confirmDelete(item) }
        Button(T("移动到文件夹")) { moveVideoTarget = item }
        if item.isAudio {
            Button(T("另存为…")) { saveAs(item) }
        }
    }

    func confirmDelete(_ item: VideoItem) {
        guard MacAlerts.confirmDelete(
            title: T("删除「{1}」？", item.title),
            message: T("视频文件会从视频库中移除，且不可恢复。")
        ) else { return }
        library.deleteVideo(item.id)
    }
}
