import AppKit
import SwiftUI
import LeogotoPlayCore

struct MacVideoCard<MenuContent: View>: View {
    let item: VideoItem
    var onPlay: () -> Void
    var onEdit: (() -> Void)? = nil
    var onLongPress: (() -> Void)? = nil
    /// 多选：被选中时画一圈强调色
    var isSelected: Bool = false
    /// ⌘ / ⇧ 单击：切换到选中状态（不播放）
    var onToggleSelection: (() -> Void)? = nil
    /// 拖拽载荷（`lib:uuid|uuid`）；为空表示不参与拖拽
    var dragPayload: (() -> String?)? = nil
    /// 拖到 Finder 时要复制的文件 URL（多选时是整组）
    var dragFileURLs: (() -> [URL])? = nil
    /// 拖着走的小徽标文案
    var dragBadgeText: String? = nil
    @ViewBuilder var menuContent: MenuContent

    @State private var hovering = false
    @AppStorage(MacLibraryDisplayPrefs.showsExtensionsKey) private var showsExtensions = true

    private var displayName: String {
        MacLibraryDisplayPrefs.displayName(for: item, showsExtensions: showsExtensions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                // 用无内在尺寸的 Color.clear 定 16:10 比例，缩略图放 overlay：
                // 竖屏素材直接贴在缩略图上会把卡片撑高（长宽比被素材反向决定）
                Color.clear
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        // GeometryReader 一定按父级给的尺寸布局，素材再怎么长宽比都撑不大
                        GeometryReader { geo in
                            MacThumbnailView(thumbnailName: item.thumbnailName,
                                             cornerRadius: 8,
                                             placeholderSymbol: item.isAudio ? "music.note" : "video.fill")
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text(item.duration.timecode)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if item.isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(MacTheme.accent, in: Circle())
                        .padding(6)
                }
            }
            .overlay(alignment: .center) {
                if hovering {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .padding(14)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(displayName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            HStack(spacing: 4) {
                Text("\(item.fileSize.fileSizeText) · \(item.duration.timecode)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "play.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.35))
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .fill(hovering ? Color.white.opacity(0.06) : MacTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .stroke(isSelected ? MacTheme.accent : Color.white.opacity(hovering ? 0.16 : 0.06),
                        lineWidth: isSelected ? 2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous))
        .overlay {
            MacPressHoldOverlay(
                onTap: onPlay,
                onLongPress: { onLongPress?() },
                onSecondary: { onLongPress?() },
                onHoverChange: { hovering = $0 },
                dragPayload: dragPayload,
                dragFileURLs: dragFileURLs,
                dragBadgeText: dragBadgeText,
                onAdditiveTap: onToggleSelection
            )
            .clipShape(RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous))
        }
        .help(T("单击播放，右键更多操作；⌘ 单击多选后一起拖到文件夹"))
    }
}

struct MacFolderCard: View {
    let folder: VideoFolder
    let videoCount: Int
    let coverThumbnails: [String?]
    var onOpen: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(MacTheme.accent)
                Text(folder.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            HStack(spacing: 4) {
                if coverThumbnails.isEmpty {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.25))
                        .frame(height: 56)
                        .overlay(Image(systemName: "film.stack").foregroundStyle(.secondary))
                } else {
                    ForEach(Array(coverThumbnails.prefix(3).enumerated()), id: \.offset) { _, name in
                        MacThumbnailView(thumbnailName: name, cornerRadius: 6)
                            .frame(maxWidth: .infinity, maxHeight: 56)
                            .clipped()
                    }
                }
            }
            .frame(height: 56)

            Text(T("{1} 个视频", videoCount))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .stroke(Color.primary.opacity(hovering ? 0.2 : 0.06), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: onOpen)
        .help(T("双击打开文件夹"))
    }
}

// MARK: - 空状态

struct MacEmptyStateView: View {
    let symbol: String
    let title: String
    /// V6.52：可选 —— 视频区的空态只留图标 + 一句话，不要副标题和按钮
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(MacTheme.accent.opacity(0.8))
            Text(title).font(.headline)
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

// MARK: - 工具

struct MacFolderRow: View {
    let folder: VideoFolder
    let videoCount: Int
    let subfolderCount: Int
    var onOpen: () -> Void
    var onLongPress: (() -> Void)? = nil
    /// 正有素材悬停在这一行上（拖放目标高亮）
    var isDropTarget: Bool = false

    @State private var hovering = false

    private var detail: String {
        subfolderCount > 0
        ? T("{1} 个视频 · {2} 个文件夹", videoCount, subfolderCount)
        : T("{1} 个视频", videoCount)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.system(size: 22))
                .foregroundStyle(MacTheme.accent)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(folder.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.5))
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.35))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .fill(MacTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .stroke(isDropTarget ? MacTheme.accent : Color.white.opacity(hovering ? 0.16 : 0.06),
                        lineWidth: isDropTarget ? 2 : 1)
        )
        .contentShape(Rectangle())
        .overlay {
            MacPressHoldOverlay(
                onTap: onOpen,
                onLongPress: { onLongPress?() },
                onSecondary: { onLongPress?() },
                onHoverChange: { hovering = $0 }
            )
        }
    }
}

/// 视频行（列表布局）：缩略图 + 名字 + 「体积 · 日期 · 时长」，点一行就播放。
/// V3.1.15：去掉右侧 chevron 箭头（用户反馈导航指示符多余），并支持长按。

struct MacVideoRow<MenuContent: View>: View {
    let item: VideoItem
    var onPlay: () -> Void
    var onLongPress: (() -> Void)? = nil
    var isSelected: Bool = false
    var onToggleSelection: (() -> Void)? = nil
    var dragPayload: (() -> String?)? = nil
    var dragFileURLs: (() -> [URL])? = nil
    var dragBadgeText: String? = nil
    @ViewBuilder var menuContent: MenuContent

    @State private var hovering = false
    @AppStorage(MacLibraryDisplayPrefs.showsExtensionsKey) private var showsExtensions = true

    private var displayName: String {
        MacLibraryDisplayPrefs.displayName(for: item, showsExtensions: showsExtensions)
    }

    private var meta: String {
        "\(item.fileSize.fileSizeText) · \(DateText.ymd(item.createdAt)) · \(item.duration.timecode)"
    }

    var body: some View {
        HStack(spacing: 12) {
            MacThumbnailView(thumbnailName: item.thumbnailName, cornerRadius: 8,
                             placeholderSymbol: item.isAudio ? "music.note" : "video.fill")
                .frame(width: 44, height: 44)
                .clipped()

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(displayName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if item.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(MacTheme.accent)
                    }
                }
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
        .background(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .fill(hovering ? Color.white.opacity(0.06) : MacTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MacTheme.cardRadius, style: .continuous)
                .stroke(isSelected ? MacTheme.accent : Color.white.opacity(hovering ? 0.16 : 0.06),
                        lineWidth: isSelected ? 2 : 1)
        )
        .contentShape(Rectangle())
        .overlay {
            MacPressHoldOverlay(
                onTap: onPlay,
                onLongPress: { onLongPress?() },
                onSecondary: { onLongPress?() },
                onHoverChange: { hovering = $0 },
                dragPayload: dragPayload,
                dragFileURLs: dragFileURLs,
                dragBadgeText: dragBadgeText,
                onAdditiveTap: onToggleSelection
            )
        }
    }
}

/// 单击 / 长按 / 右键的 AppKit 触碰层。
/// SwiftUI 的 onLongPressGesture / contextMenu 在 ScrollView 里的行上实测收不到长按（onTap 正常），
/// 所以自己用 NSView 计时：按下 0.55s 未抬起 → 长按，抬起即取消。
