import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

extension MacLibraryView {
    // MARK: - 搜索页

    func openSearch() {
        searchText = ""
        showSearch = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { searchFieldFocused = true }
    }

    func closeSearch() {
        showSearch = false
        searchText = ""
        searchFieldFocused = false
    }

    var searchPage: some View {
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
    var searchResultsBody: some View {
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

    func searchResultRow(_ item: VideoItem) -> some View {
        let folderName = item.folderID.flatMap { library.folder(with: $0)?.name } ?? T("根目录")
        let meta = "\(folderName) · \(item.fileSize.fileSizeText) · \(item.duration.timecode)"
        return Button {
            play(item)
        } label: {
            HStack(spacing: 12) {
                MacThumbnailView(thumbnailName: item.thumbnailName, cornerRadius: 8,
                                 placeholderSymbol: item.isAudio ? "music.note" : "video.fill")
                    .frame(width: 44, height: 44)
                    .clipped()
                VStack(alignment: .leading, spacing: 3) {
                    Text(displayName(for: item))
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
}
