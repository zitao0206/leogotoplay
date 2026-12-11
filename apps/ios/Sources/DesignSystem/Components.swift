import SwiftUI
import LeogotoPlayCore

// MARK: - 缩略图缓存

/// 缩略图体积小，直接读盘 + NSCache 缓存即可。
enum ImageCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func thumbnail(named name: String?) -> UIImage? {
        guard let name, !name.isEmpty else { return nil }
        if let cached = cache.object(forKey: name as NSString) { return cached }
        let url = VideoFileStore.shared.thumbnailURL(named: name)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    /// V6.15：项目自定义封面（Covers/<key>.jpg）。同一个 key 换封面时文件会被覆盖，
    /// 缓存键带上文件修改时间，改完封面能立刻读到新图，不会一直显示旧的那张。
    static func cover(at url: URL) -> UIImage? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attrs[.modificationDate] as? Date else { return nil }
        let key = "\(url.path)|\(date.timeIntervalSince1970)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    static func clear() {
        cache.removeAllObjects()
    }
}

struct ThumbnailView: View {
    let thumbnailName: String?
    var cornerRadius: CGFloat = 12
    /// 没有缩略图时的占位图标：视频是播放胶片，音频换成音符（音频永远没有缩略图）
    var placeholderSymbol: String = "video.fill"

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [Color(hex: 0x2A2B31), Color(hex: 0x3A3230)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: placeholderSymbol)
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: thumbnailName) {
            image = ImageCache.thumbnail(named: thumbnailName)
        }
    }
}

/// V6.15：最近编辑卡片的封面 —— 项目设过自定义封面就显示它，没设过退回当前视频第一帧。
/// 自定义封面在 Covers/、缩略图在 Thumbnails/，是两套不同命名的文件，ThumbnailView 只认后者，
/// 所以这里单独做一层：有封面走 coverURL，没有/文件失效就走原来的首帧缩略图。
struct ProjectCoverView: View {
    let coverURL: URL?
    let thumbnailName: String?
    var cornerRadius: CGFloat = 10

    @State private var image: UIImage?
    private var token: String { (coverURL?.path ?? "") + "|" + (thumbnailName ?? "") }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [Color(hex: 0x2A2B31), Color(hex: 0x3A3230)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "video.fill")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: token) {
            image = coverURL.flatMap { ImageCache.cover(at: $0) }
                ?? ImageCache.thumbnail(named: thumbnailName)
        }
    }
}

// MARK: - 视频卡片

struct VideoCard: View {
    let item: VideoItem
    var showsFolderName: Bool = false
    var folderName: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                ThumbnailView(
                    thumbnailName: item.thumbnailName,
                    cornerRadius: 14,
                    placeholderSymbol: item.isAudio ? "music.note" : "video.fill"
                )
                    .aspectRatio(16 / 10, contentMode: .fit)

                Text(item.duration.timecode)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.65), in: Capsule())
                    .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if item.isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(Theme.accent, in: Circle())
                        .padding(6)
                }
            }

            Text(item.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)

            if showsFolderName {
                Text(folderName ?? L("未分类"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 视频列表行（V1.0.3）

/// 与文件夹行同一套 cell 样式：左侧缩略图 / 图标，标题「名称.mp4」，第二行是
/// 大小 · 添加日期 · 时长，右侧 chevron。
struct VideoListRow: View {
    let item: VideoItem
    /// 完整层级路径，用于「全部视频」这类跨目录列表；nil 时不展示。
    var folderPath: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            ThumbnailView(
                thumbnailName: item.thumbnailName,
                cornerRadius: 8,
                placeholderSymbol: item.isAudio ? "music.note" : "video.fill"
            )
                .frame(width: 52, height: 52)
                .clipped()

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayNameWithExtension)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                // 大字号下单行放不下三项，自动换成两行，避免大小/日期/时长全被省略号吃掉。
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Text(item.fileSize.fileSizeText)
                        Text(item.createdAt.dateText)
                        Text(item.duration.listTimecode)
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 10) {
                            Text(item.fileSize.fileSizeText)
                            Text(item.createdAt.dateText)
                        }
                        Text(item.duration.listTimecode)
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let folderPath {
                Text(folderPath)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surface)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - 文件夹列表行（V2.0.1）

/// 列表形式的文件夹行：图标 + 名称 + 视频数量。
struct FolderListRow: View {
    let folder: VideoFolder
    let videoCount: Int
    var subfolderCount: Int = 0

    private var subtitle: String {
        subfolderCount > 0 ? L("{1} 个视频 · {2} 个文件夹", videoCount, subfolderCount) : L("{1} 个视频", videoCount)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text(folder.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
        .padding(12)
        .frame(minHeight: 76)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surface)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - 文件夹卡片

struct FolderCard: View {
    let folder: VideoFolder
    let videoCount: Int
    let coverThumbnails: [String?]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(Theme.accent)
                Text(folder.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            HStack(spacing: 4) {
                if coverThumbnails.isEmpty {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.surfaceElevated)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .overlay(Image(systemName: "film.stack").foregroundStyle(.secondary))
                } else {
                    ForEach(Array(coverThumbnails.prefix(3).enumerated()), id: \.offset) { _, name in
                        ThumbnailView(thumbnailName: name, cornerRadius: 8)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .clipped()
                    }
                }
            }

            Text(L("{1} 个视频", videoCount))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.inkStroke, lineWidth: 1)
        )
    }
}

// MARK: - 空状态

struct EmptyStateView: View {
    let symbol: String
    let title: String
    /// 标题下的一句说明；传 nil 就只留图标和标题
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.accent.opacity(0.85))
                .padding(.bottom, 2)

            Text(title)
                .font(.headline)

            if let message, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
    }
}

// MARK: - 按钮样式

struct PrimaryButtonStyle: ButtonStyle {
    var fillsWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.accentGradient)
            )
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// 暗红底主按钮：Library 空状态的「从相册添加」专用
struct DarkRedButtonStyle: ButtonStyle {
    var fillsWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.darkRedGradient)
            )
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.accent.opacity(0.6), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - 小组件

struct StatItem: View {
    let value: String
    let title: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Toast

struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message {
                Text(message)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.8), in: Capsule())
                    .padding(.bottom, 28)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .onAppear {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 2_200_000_000)
                            withAnimation(.easeOut(duration: 0.2)) { self.message = nil }
                        }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View {
        modifier(ToastModifier(message: message))
    }
}
