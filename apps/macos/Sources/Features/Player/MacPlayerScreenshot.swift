import AVFoundation
import AppKit
import SwiftUI
import LeogotoPlayCore

extension MacPlayerView {
    // MARK: - 截图 / 画中画

    /// 存到 `~/Downloads/LeoCool`。
    /// 为什么不存「图片」：App Sandbox 下 `~/Pictures` 属于受保护资源，没有
    /// `com.apple.security.assets.pictures.read-write` 就写不进去，会报
    /// 「你没有将文件 … 保存到文件夹图片中的权限」。entitlements 里已经有
    /// `files.downloads.read-write`，下载目录可以直接写，不用弹保存面板。
    func captureFrame() {
        guard let asset = player.currentItem?.asset else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        do {
            let image = try generator.copyCGImage(
                at: CMTime(seconds: progress, preferredTimescale: 600),
                actualTime: nil
            )
            let rep = NSBitmapImageRep(cgImage: image)
            guard let data = rep.representation(using: .png, properties: [:]) else { return }

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = T("截图-{1}.png", formatter.string(from: Date()))
            let directory = FileManager.default
                .urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("LeoCool", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name))
            toast = T("已保存到 下载/LeoCool/{1}", name)
            dismissToast()
        } catch {
            toast = T("截帧失败：{1}", error.localizedDescription)
            dismissToast()
        }
    }

    func dismissToast() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        }
    }
}
