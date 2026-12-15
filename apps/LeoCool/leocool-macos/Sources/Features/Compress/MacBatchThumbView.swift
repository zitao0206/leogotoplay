import AppKit
import AVFoundation
import SwiftUI

/// 批量压缩队列里的小缩略图：从源文件现场抽一帧，不写视频库、不落盘。
/// 源可能是任意 Finder 路径（还没进库），所以不能复用 MacThumbnailView 的「缩略图文件名」。
struct MacBatchThumbView: View {
    let url: URL

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: 0x2A2B31))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "film")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .task {
            guard image == nil else { return }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 120, height: 90)
            let time = CMTime(seconds: 0.1, preferredTimescale: 600)
            if let cg = try? generator.copyCGImage(at: time, actualTime: nil) {
                let ns = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                await MainActor.run { image = ns }
            }
        }
    }
}
