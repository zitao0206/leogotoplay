import AVFoundation
import Foundation
import Photos

/// V5.0：一键分割视频（对齐 macOS 端 MacVideoSplit）。
/// 把一段视频按累计边界均分成 N 段，先走透传（无损、快），失败再退回高质量重编码。
enum VideoSplitPrefs {
    static let partsKey = "split.parts"
}

/// 分割出来的一段
struct SplitPart: Identifiable {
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

/// 带一位小数的时间码：00:03.3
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

enum VideoSplitError: LocalizedError {
    case tooShort
    case noVideoTrack
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .tooShort: return L("视频太短，分出来每段不到 1 秒了")
        case .noVideoTrack: return L("这个视频没有可分割的画面轨道")
        case .exportFailed(let reason): return L("分割失败：{1}", reason)
        }
    }
}

struct SplitResult {
    var parts: [SplitPart]
    var tempDir: URL
    /// 原片名，导出时当文件名前缀
    var baseName: String

    var totalDuration: Double { parts.reduce(0) { $0 + $1.duration } }
}

enum VideoSplitter {

    static let minParts = 2
    static let maxParts = 20
    /// 每段最短 1 秒，短于这个就没法分了
    static let minPartDuration = 1.0

    static func canSplit(duration: Double, parts: Int) -> Bool {
        parts >= minParts && parts <= maxParts && duration / Double(parts) >= minPartDuration
    }

    /// 允许的最大段数（受最短 1 秒限制）
    static func maxPartsAllowed(duration: Double) -> Int {
        guard duration.isFinite, duration > 0 else { return minParts }
        return max(minParts, min(maxParts, Int(duration / minPartDuration)))
    }

    /// 按累计边界均分，最后一段吃掉取整余量，保证首尾对得上原片
    static func plan(duration: Double, parts: Int) -> [SplitPart] {
        guard parts > 0, duration > 0 else { return [] }
        var result: [SplitPart] = []
        for index in 0..<parts {
            let start = duration * Double(index) / Double(parts)
            let end = index == parts - 1 ? duration : duration * Double(index + 1) / Double(parts)
            result.append(SplitPart(index: index + 1, start: start, end: end))
        }
        return result
    }

    static func run(
        url: URL,
        parts: Int,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> SplitResult {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard (try? await asset.loadTracks(withMediaType: .video))?.isEmpty == false else {
            throw VideoSplitError.noVideoTrack
        }
        guard canSplit(duration: duration, parts: parts) else {
            throw VideoSplitError.tooShort
        }

        let baseName = url.deletingPathExtension().lastPathComponent
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("split-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        var planned = plan(duration: duration, parts: parts)

        for index in planned.indices {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: tempDir)
                throw CancellationError()
            }
            let part = planned[index]
            let output = tempDir.appendingPathComponent("\(baseName)-\(part.index).mp4")
            onProgress(Double(index) / Double(parts), L("正在切第 {1} / {2} 段", part.index, parts))

            let range = CMTimeRange(
                start: CMTime(seconds: part.start, preferredTimescale: 600),
                duration: CMTime(seconds: part.end - part.start, preferredTimescale: 600)
            )
            do {
                try await export(asset: asset, range: range, to: output)
            } catch {
                try? FileManager.default.removeItem(at: tempDir)
                throw VideoSplitError.exportFailed(error.localizedDescription)
            }

            let attributes = try? FileManager.default.attributesOfItem(atPath: output.path)
            planned[index].url = output
            planned[index].fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }

        onProgress(1.0, L("分割完成"))
        return SplitResult(parts: planned, tempDir: tempDir, baseName: baseName)
    }

    /// 先试透传（快、无损）；透传在个别封装上会失败，退回高质量重编码
    private static func export(asset: AVURLAsset, range: CMTimeRange, to url: URL) async throws {
        var lastError: Error?

        if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) {
            session.outputURL = url
            session.outputFileType = .mp4
            session.timeRange = range
            await run(session)
            if session.status == .completed, FileManager.default.fileExists(atPath: url.path) { return }
            lastError = session.error
            try? FileManager.default.removeItem(at: url)
        }

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw lastError ?? VideoSplitError.exportFailed(L("这台设备不支持这种编码"))
        }
        session.outputURL = url
        session.outputFileType = .mp4
        session.timeRange = range
        await run(session)
        guard session.status == .completed, FileManager.default.fileExists(atPath: url.path) else {
            throw session.error ?? lastError ?? VideoSplitError.exportFailed(L("导出没有完成"))
        }
    }

    private static func run(_ session: AVAssetExportSession) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                continuation.resume()
            }
        }
    }

    /// 分割产生的临时文件在退出页面时一并清掉
    static func cleanUp(_ result: SplitResult?) {
        guard let result else { return }
        try? FileManager.default.removeItem(at: result.tempDir)
    }

    // MARK: 估时

    static func estimate(duration: Double, parts: Int) -> TimeInterval {
        max(2, duration * 0.02 + Double(parts) * 0.6)
    }

    static func estimateLabel(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return L("约 {1} 秒", total) }
        let m = total / 60
        let r = total % 60
        return r == 0 ? L("约 {1} 分钟", m) : L("约 {1} 分 {2} 秒", m, r)
    }

    // MARK: 保存

    /// V6.8：先问一次「添加到相册」权限，拿不到就返回 false 交给界面弹可操作的提示，
    /// 避免逐段写入时静默失败、用户以为没导出任何东西。
    static func ensureAddPermission() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch current {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let asked = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            return asked == .authorized || asked == .limited
        default:
            return false
        }
    }

    /// 把分好的某一段写进相册
    static func saveToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw VideoSplitError.exportFailed(L("没有相册写入权限，请到系统设置里允许后再试"))
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}
