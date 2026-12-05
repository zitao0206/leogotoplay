import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacPlayerView {
    // MARK: - 截图 / 画中画

    /// 首选项里存的是「上次截图落在哪个文件夹」的安全作用域书签。
    /// App 是沙盒的：`~/Pictures` 属于受保护资源，没有
    /// `com.apple.security.assets.pictures.read-write` 就写不进去，
    /// 报的正是「你没有将文件 LeoCool 保存到文件夹图片中的权限」。
    /// 走用户选择（NSSavePanel）拿到的目录会附带沙盒授权，书签存下来后
    /// 后续截图直接写回同一目录，不再每次都弹面板。
    private static let screenshotFolderBookmarkKey = "screenshotFolderBookmark"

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

            if let url = saveScreenshot(data, suggestedName: name) {
                toast = T("已保存到 {1}", Self.displayPath(for: url))
            }
            dismissToast()
        } catch {
            toast = T("截帧失败：{1}", error.localizedDescription)
            dismissToast()
        }
    }

    /// 先试上次授权的文件夹；没有书签或写失败（目录被删、授权失效）时
    /// 请用户选一次保存位置，选完把这个目录的书签记住。
    private func saveScreenshot(_ data: Data, suggestedName: String) -> URL? {
        if let directory = Self.authorizedScreenshotFolder() {
            defer { directory.stopAccessingSecurityScopedResource() }
            let url = directory.appendingPathComponent(suggestedName)
            if (try? data.write(to: url)) != nil { return url }
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.directoryURL = Self.defaultScreenshotFolder()
        panel.title = T("保存截图")
        panel.prompt = T("保存")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        Self.rememberScreenshotFolder(url.deletingLastPathComponent())
        do {
            try data.write(to: url)
            return url
        } catch {
            toast = T("截帧失败：{1}", error.localizedDescription)
            return nil
        }
    }

    // MARK: - 目录书签

    private static func defaultScreenshotFolder() -> URL {
        FileManager.default
            .urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LeoCool", isDirectory: true)
    }

    private static func authorizedScreenshotFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: screenshotFolderBookmarkKey) else {
            return nil
        }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else { return nil }
        // 书签过期（目录被移动 / 重命名）就当没有，下次重新让用户选。
        if isStale { return nil }
        // 拿到访问权后由调用方在写完立刻 stop，避免一直占着作用域名额。
        guard url.startAccessingSecurityScopedResource() else { return nil }
        return url
    }

    private static func rememberScreenshotFolder(_ url: URL) {
        guard let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        UserDefaults.standard.set(data, forKey: screenshotFolderBookmarkKey)
    }

    /// 沙盒容器外的绝对路径直接给用户看没意义，缩成「图片/LeoCool/xxx.png」这种。
    private static func displayPath(for url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var path = url.path
        if path.hasPrefix(home + "/") {
            path = String(path.dropFirst(home.count + 1))
        }
        let localized = path
            .replacingOccurrences(of: "^Pictures/", with: "\(T("图片"))/", options: .regularExpression)
            .replacingOccurrences(of: "^Downloads/", with: "\(T("下载"))/", options: .regularExpression)
            .replacingOccurrences(of: "^Desktop/", with: "\(T("桌面"))/", options: .regularExpression)
            .replacingOccurrences(of: "^Documents/", with: "\(T("文稿"))/", options: .regularExpression)
        return localized
    }

    func dismissToast() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        }
    }
}
