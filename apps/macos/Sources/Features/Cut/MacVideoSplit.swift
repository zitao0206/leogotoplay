import AppKit
import AVFoundation
import LeogotoPlayCore
import SwiftUI

// MARK: - 数据

enum MacVideoSplitPrefs {
    static let partsKey = "split.parts"
}

/// 分割出来的一段
struct MacSplitPart: Identifiable {
    let id = UUID()
    /// 第几段，从 1 开始
    let index: Int
    var start: Double
    var end: Double
    var url: URL?
    var fileSize: Int64 = 0

    var duration: Double { max(0, end - start) }
    var timeLabel: String { "\(splitStamp(start)) – \(splitStamp(end))" }
}

/// 带一位小数的时间码：00:03.3，半个字的差别在这类分段上比整秒更有用
func splitStamp(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "00:00.0" }
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = seconds - Double(h * 3600 + m * 60)
    if h > 0 {
        return String(format: "%d:%02d:%04.1f", h, m, s)
    }
    return String(format: "%02d:%04.1f", m, s)
}

enum MacVideoSplitError: LocalizedError {
    case tooShort
    case noVideoTrack
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .tooShort: return T("视频太短，分出来每段不到 1 秒了")
        case .noVideoTrack: return T("这个视频没有可分割的画面轨道")
        case .exportFailed(let reason): return T("分割失败：{1}", reason)
        }
    }
}

struct MacSplitResult {
    var parts: [MacSplitPart]
    var tempDir: URL
    /// 原片名，导出时当文件名前缀
    var baseName: String

    var totalDuration: Double { parts.reduce(0) { $0 + $1.duration } }
}

// MARK: - 分割器

enum MacVideoSplitter {

    static let minParts = 2
    static let maxParts = 20
    /// 每段最短 1 秒，短于这个就没法分了
    static let minPartDuration = 1.0

    static func canSplit(duration: Double, parts: Int) -> Bool {
        parts >= minParts && parts <= maxParts && duration / Double(parts) >= minPartDuration
    }

    /// 按累计边界均分，最后一段吃掉取整余量，保证首尾对得上原片
    static func plan(duration: Double, parts: Int) -> [MacSplitPart] {
        guard parts > 0, duration > 0 else { return [] }
        var result: [MacSplitPart] = []
        for index in 0..<parts {
            let start = duration * Double(index) / Double(parts)
            let end = index == parts - 1 ? duration : duration * Double(index + 1) / Double(parts)
            result.append(MacSplitPart(index: index + 1, start: start, end: end))
        }
        return result
    }

    /// 纯转封装切割（不重编码，画质与体积都不变），失败再退回重编码
    static func run(
        url: URL,
        parts: Int,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> MacSplitResult {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard (try? await asset.loadTracks(withMediaType: .video))?.isEmpty == false else {
            throw MacVideoSplitError.noVideoTrack
        }
        guard canSplit(duration: duration, parts: parts) else {
            throw MacVideoSplitError.tooShort
        }

        let baseName = url.deletingPathExtension().lastPathComponent
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac-split-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        var planned = plan(duration: duration, parts: parts)

        for index in planned.indices {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: tempDir)
                throw CancellationError()
            }
            let part = planned[index]
            let output = tempDir.appendingPathComponent("\(baseName)-\(part.index).mp4")
            onProgress(Double(index) / Double(parts), T("正在切第 {1} / {2} 段", part.index, parts))

            let range = CMTimeRange(
                start: CMTime(seconds: part.start, preferredTimescale: 600),
                duration: CMTime(seconds: part.end - part.start, preferredTimescale: 600)
            )
            do {
                try await export(asset: asset, range: range, to: output)
            } catch {
                try? FileManager.default.removeItem(at: tempDir)
                throw MacVideoSplitError.exportFailed(error.localizedDescription)
            }

            let attributes = try? FileManager.default.attributesOfItem(atPath: output.path)
            planned[index].url = output
            planned[index].fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }

        onProgress(1.0, T("分割完成"))
        return MacSplitResult(parts: planned, tempDir: tempDir, baseName: baseName)
    }

    /// 先试透传（快、无损）；透传在个别封装上会失败，退回高质量重编码
    private static func export(asset: AVURLAsset, range: CMTimeRange, to url: URL) async throws {
        var lastError: Error?

        if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) {
            session.outputURL = url
            session.outputFileType = .mp4
            session.timeRange = range
            await session.export()
            if session.status == .completed, fileExists(url) { return }
            lastError = session.error
            try? FileManager.default.removeItem(at: url)
        }

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw lastError ?? MacVideoSplitError.exportFailed(T("这台机器不支持这种编码"))
        }
        session.outputURL = url
        session.outputFileType = .mp4
        session.timeRange = range
        await session.export()
        guard session.status == .completed, fileExists(url) else {
            throw session.error ?? lastError ?? MacVideoSplitError.exportFailed(T("导出没有完成"))
        }
    }

    private static func fileExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// 分割产生的临时文件在关窗时一并清掉
    static func cleanUp(_ result: MacSplitResult?) {
        guard let result else { return }
        try? FileManager.default.removeItem(at: result.tempDir)
    }

    // MARK: 估时

    static func estimate(duration: Double, parts: Int) -> TimeInterval {
        max(2, duration * 0.02 + Double(parts) * 0.6)
    }

    static func estimateLabel(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return T("约 {1} 秒", total) }
        let m = total / 60
        let r = total % 60
        return r == 0 ? T("约 {1} 分钟", m) : T("约 {1} 分 {2} 秒", m, r)
    }
}

// MARK: - 独立窗口

@MainActor
final class MacVideoSplitWindowManager: NSObject, NSWindowDelegate {
    static let shared = MacVideoSplitWindowManager()

    private var window: NSWindow?

    func open(library: LibraryStore) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.title = T("一键分割视频")
        window.subtitle = "LeoCool"
        window.minSize = NSSize(width: 840, height: 640)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        window.center()
        window.delegate = self

        let testPath = UserDefaults.standard.string(forKey: "videoSplitTestURL")
        let root = MacVideoSplitView(
            library: library,
            onClose: { [weak window] in window?.close() },
            debugURL: testPath.map { URL(fileURLWithPath: $0) }
        )
        .tint(MacTheme.accent)
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
