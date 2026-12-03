import AVFoundation
import AppKit
import SwiftUI
import LeogotoPlayCore

extension MacPlayerView {
    // MARK: - 播放列表

    /// 右侧侧边栏（从窗口右边缘滑出，占满高度）
    var playlistSidebar: some View {
        let items = playlistItems
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(T("播放列表"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(items.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer(minLength: 0)
                Button {
                    showPlaylist = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Divider().opacity(0.15)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(items) { video in
                        Button {
                            if video.id != current.id { load(video) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: video.id == current.id ? "speaker.wave.2.fill" : "play.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(video.id == current.id ? MacTheme.accent : Color.white.opacity(0.4))
                                    .frame(width: 14)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(video.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Text(video.duration.timecode)
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(video.id == current.id ? Color.white.opacity(0.10) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
        }
        .frame(width: 300)
        .frame(maxHeight: .infinity)
        .background(Color(white: 0.07))
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
        }
    }

    /// 当前视频所在文件夹里的全部视频，按创建时间倒序（= 列表里看到的顺序）
    var playlistItems: [VideoItem] {
        let scope = library.videos(in: current.folderID)
        let list = scope.isEmpty ? library.videos(in: nil) : scope
        return list.sorted { $0.createdAt > $1.createdAt }
    }
}
