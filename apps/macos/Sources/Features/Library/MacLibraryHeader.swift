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
                    // 标题本身就是「根目录」落点：在子文件夹里把视频拖到标题上即可移回根目录
                    // （拖放统一由页面接收，这里只负责坐标命中与提示，见 MacLibraryView）
                    .help(openFolderID == nil ? "" : T("把视频拖到这里移回根目录"))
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
}
