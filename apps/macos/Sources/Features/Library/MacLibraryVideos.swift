import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

extension MacLibraryView {
    // MARK: - 视频

    var videoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // V6.52：空列表时不显示「视频」标题 —— 整块只剩空态，标题没有任何信息量
            if !displayedVideos.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(T("视频"))
                        .font(.system(size: 17, weight: .semibold))
                    Text(T("{1} 个 · {2}", displayedVideos.count, displayedSize))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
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

    /// 拖出去的载荷：选中了就带上整组，没选中就只有自己
    func dragPayload(for item: VideoItem) -> String {
        let ids = selectedVideoIDs.contains(item.id)
            ? displayedVideos.map(\.id).filter { selectedVideoIDs.contains($0) }
            : [item.id]
        return LibraryDragPayload.make(ids)
    }

    func dragBadge(for item: VideoItem) -> String {
        let count = selectedVideoIDs.contains(item.id) ? selectedVideoIDs.count : 1
        return count > 1 ? T("{1} 个视频", count) : displayName(for: item)
    }

    /// 拖到 Finder 时带出去的文件：多选时整组，否则只带当前这条。
    func dragFileURLs(for item: VideoItem) -> [URL] {
        let items = selectedVideoIDs.contains(item.id)
            ? displayedVideos.filter { selectedVideoIDs.contains($0.id) }
            : [item]
        return items.map(\.fileURL)
    }

    @ViewBuilder
    var videoContent: some View {
            if displayedVideos.isEmpty {
                // V6.52：只留图标 + 一句空态文案。导入走右上角导入按钮 / 拖拽 / 右键，
                // 空态里再放一个「从本地导入」按钮是重复入口。
                MacEmptyStateView(
                    symbol: "film.stack",
                    title: openFolderID == nil ? T("还没有视频") : T("这个文件夹还是空的")
                )
                .frame(height: 320)
            } else if videoLayout == "list" {
                VStack(spacing: 8) {
                    ForEach(displayedVideos) { item in
                        MacVideoRow(
                            item: item,
                            onPlay: { play(item) },
                            onLongPress: { showActions(for: item) },
                            isSelected: selectedVideoIDs.contains(item.id),
                            onToggleSelection: { toggleSelection(item) },
                            dragPayload: { dragPayload(for: item) },
                            dragFileURLs: { dragFileURLs(for: item) },
                            dragBadgeText: dragBadge(for: item)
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
                            onLongPress: { showActions(for: item) },
                            isSelected: selectedVideoIDs.contains(item.id),
                            onToggleSelection: { toggleSelection(item) },
                            dragPayload: { dragPayload(for: item) },
                            dragFileURLs: { dragFileURLs(for: item) },
                            dragBadgeText: dragBadge(for: item)
                        ) {
                            videoMenuActions(for: item)
                        }
                    }
                }
            }
    }
}
