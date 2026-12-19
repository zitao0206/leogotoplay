import SwiftUI

/// 列表里的方块缩略图。图片、视频直接画首帧，其他类型回退到原来的系统图标。
public struct DropFileThumbnail: View {
    public var url: URL?
    public var fallbackIcon: String
    public var fallbackColor: Color
    public var size: CGSize
    public var cornerRadius: CGFloat
    /// 视频角上加一个小播放标记，免得和图片混淆。
    public var showsVideoBadge: Bool

    @State private var image: CGImage?
    @State private var failed = false

    public init(
        url: URL?,
        fallbackIcon: String,
        fallbackColor: Color,
        size: CGSize,
        cornerRadius: CGFloat = 4,
        showsVideoBadge: Bool = true
    ) {
        self.url = url
        self.fallbackIcon = fallbackIcon
        self.fallbackColor = fallbackColor
        self.size = size
        self.cornerRadius = cornerRadius
        self.showsVideoBadge = showsVideoBadge
    }

    private var isVideo: Bool {
        guard let url else { return false }
        return ["mp4", "mov", "m4v", "mkv", "avi", "webm"].contains(url.pathExtension.lowercased())
    }

    public var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                fallback
            }
            if isVideo, showsVideoBadge, image != nil {
                Image(systemName: "play.fill")
                    .font(.system(size: max(7, size.height * 0.3), weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 1.5)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.black.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: url) { await load() }
    }

    private var fallback: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(fallbackColor.opacity(0.12))
            .overlay(
                Image(systemName: fallbackIcon)
                    .font(.system(size: max(9, size.height * 0.52)))
                    .foregroundStyle(fallbackColor)
            )
    }

    private func load() async {
        guard let url, DropThumbnailLoader.supports(url) else {
            image = nil
            failed = true
            return
        }
        let target = CGSize(width: size.width * 2, height: size.height * 2)
        if let cached = DropThumbnailLoader.shared.cached(for: url, size: target) {
            image = cached
            failed = false
            return
        }
        image = nil
        failed = false
        let resolved = await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
            DropThumbnailLoader.shared.load(for: url, size: target) { result in
                continuation.resume(returning: result)
            }
        }
        guard !Task.isCancelled else { return }
        image = resolved
        failed = resolved == nil
    }
}
