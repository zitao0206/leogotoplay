import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

extension MacLibraryView {
    // MARK: - 头部

    var header: some View {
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
}

extension MacLibraryView {
    // MARK: - 统计条（视频 / 占用空间 / 总时长，参考 iOS）

    var statsBar: some View {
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

    func statItem(value: String, title: String) -> some View {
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
}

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
}

extension MacLibraryView {
    // MARK: - 视频

    var videoSection: some View {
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
    var videoContent: some View {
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
}
