import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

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
