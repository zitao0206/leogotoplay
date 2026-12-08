import AppKit
import SwiftUI
import LeogotoPlayCore

/// macOS 端缩略图缓存：读盘 -> NSImage -> NSCache。
enum MacImageCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func thumbnail(named name: String?) -> NSImage? {
        guard let name, !name.isEmpty else { return nil }
        if let cached = cache.object(forKey: name as NSString) { return cached }
        let url = VideoFileStore.shared.thumbnailURL(named: name)
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    static func clear() {
        cache.removeAllObjects()
    }
}

struct MacThumbnailView: View {
    let thumbnailName: String?
    var cornerRadius: CGFloat = MacTheme.cardRadius
    /// 没有封面时的占位图标：音频用音符，视频用胶片
    var placeholderSymbol: String = "video.fill"

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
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
            image = MacImageCache.thumbnail(named: thumbnailName)
        }
    }
}

// MARK: - 卡片
