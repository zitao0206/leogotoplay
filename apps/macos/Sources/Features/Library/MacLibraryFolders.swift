import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

extension MacLibraryView {
    // MARK: - 根目录（文件夹与视频共用一个 section）

    var hasRootContent: Bool {
        !library.subfolders(in: nil).isEmpty || !displayedVideos.isEmpty
    }

    var rootSectionHeader: some View {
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

    var rootSection: some View {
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

    var rootFolderRows: some View {
        VStack(spacing: 8) {
            ForEach(library.subfolders(in: nil)) { folder in
                MacFolderRow(
                    folder: folder,
                    videoCount: library.videoCount(in: folder.id),
                    subfolderCount: library.subfolderCount(in: folder.id),
                    onOpen: { openFolderID = folder.id },
                    onLongPress: { showFolderActionsPanel(for: folder) },
                    isDropTarget: dropTargetFolderID == folder.id
                        && dropTargetFolderID != openFolderID
                )
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: FolderFramePreferenceKey.self,
                            value: [folder.id: proxy.frame(in: .named(MacLibraryView.pageSpace))]
                        )
                    }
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

    var rootEmptyPage: some View {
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
}

extension MacLibraryView {

    // MARK: - 子文件夹（进入文件夹后展示它自己的下级文件夹）

    var subfolderSection: some View {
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
                            onLongPress: { showFolderActionsPanel(for: folder) },
                            isDropTarget: dropTargetFolderID == folder.id
                                && dropTargetFolderID != openFolderID
                        )
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: FolderFramePreferenceKey.self,
                                    value: [folder.id: proxy.frame(in: .named(MacLibraryView.pageSpace))]
                                )
                            }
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
}

extension MacLibraryView {
}
