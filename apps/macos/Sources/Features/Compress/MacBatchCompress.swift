import AppKit
import AVFoundation
import UniformTypeIdentifiers
import LeogotoPlayCore

// MARK: - 档位

/// 批量压缩的统一档位：一次选好，套用到队列里每一条。
/// 映射现有 VideoExporter.Quality，Core 导出链路零改动。
enum MacBatchPreset: String, CaseIterable, Identifiable {
    case small
    case balanced
    case quality

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return T("省空间")
        case .balanced: return T("均衡")
        case .quality: return T("高质量")
        }
    }

    var hint: String {
        switch self {
        case .small: return "720p"
        case .balanced: return "1080p"
        case .quality: return T("原始")
        }
    }

    var exportQuality: VideoExporter.Quality {
        switch self {
        case .small: return .p720
        case .balanced: return .p1080
        case .quality: return .highest
        }
    }
}

// MARK: - 队列项

/// 批量压缩队列里的一条任务。
struct MacBatchJob: Identifiable {
    let id = UUID()
    /// 沙盒内的源文件 URL（导入时就地落盘/引用）
    let sourceURL: URL
    var title: String
    var fileSize: Int64 = 0
    var duration: Double = 0

    enum Status: Equatable {
        case waiting
        case compressing
        case done
        case failed
    }

    var status: Status = .waiting
    /// 0...1，当前这一条的压缩进度
    var progress: Double = 0
    /// 压缩产物在目标目录里的最终 URL
    var outputURL: URL?
    /// 输出体积
    var outputSize: Int64 = 0
    var error: String?

    var sizeLabel: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    /// 压缩产物的可读体积，用于结果行「压缩前 → 压缩后」对比。
    var outputSizeLabel: String {
        ByteCountFormatter.string(fromByteCount: outputSize, countStyle: .file)
    }

    /// 体积变化徽标：变小返回 "-87%"（省了），变大返回 "+12%"，
    /// 无有效数据或几乎不变时返回 nil。纯数字 + 符号，天然免翻译。
    var sizeChangeLabel: (text: String, isSaving: Bool)? {
        guard fileSize > 0, outputSize > 0 else { return nil }
        let delta = Double(outputSize - fileSize) / Double(fileSize) * 100
        let pct = Int(abs(delta).rounded())
        guard pct > 0 else { return nil }
        return delta < 0 ? ("-\(pct)%", true) : ("+\(pct)%", false)
    }

    var durationLabel: String { duration.timecode }
}

// MARK: - 目标目录

enum MacBatchDestination {
    /// 默认目录：下载文件夹下的 LeoCool 批量压缩
    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent(T("LeoCool 批量压缩"), isDirectory: true)
    }
}

// MARK: - 批量压缩器（无状态，供 ViewModel 调用）

enum MacBatchCompressor {
    /// 压缩单条：走现有 VideoExporter（全片 range），导出到临时目录，
    /// 再复制到目标目录。文件名 = 原名 + "_压缩"，不覆盖原片。
    /// - Returns: 目标目录里的最终 URL
    @discardableResult
    static func compress(
        job: MacBatchJob,
        preset: MacBatchPreset,
        into directory: URL,
        progress: (@MainActor (Double) -> Void)? = nil
    ) async throws -> URL {
        let source = job.sourceURL
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let duration = (try? await AVURLAsset(url: source).load(.duration).seconds) ?? 0
        let range: ClosedRange<Double> = 0...max(0.1, duration)

        // 复用 Core 现有导出：已处理 preferredTransform、音轨对齐、边界裁剪。
        let tempURL = try await VideoExporter.export(
            videoURL: source,
            trimRange: range,
            isMuted: false,
            quality: preset.exportQuality,
            progressHandler: progress
        )
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let baseName = source.deletingPathExtension().lastPathComponent
        let fileName = "\(baseName)_\(T("压缩")).mp4"
        var dest = directory.appendingPathComponent(fileName)
        // 同名避让：绝不覆盖已有文件
        var index = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = directory.appendingPathComponent("\(baseName)_\(T("压缩"))-\(index).mp4")
            index += 1
        }
        try FileManager.default.copyItem(at: tempURL, to: dest)
        return dest
    }

    /// 读取一个视频文件的基本信息（时长 / 体积），用于导入后的列表展示。
    static func inspect(_ url: URL) async -> (duration: Double, size: Int64) {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        return (duration, size)
    }

    /// 是不是可压缩的视频文件（按扩展名 + UTType 判断，和 LibraryDrop 一致）。
    static func isVideoFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent)
    }
}

// MARK: - 批量压缩 ViewModel

/// 队列状态与串行执行。@MainActor 保护所有 UI 状态。
@MainActor
final class MacBatchCompressViewModel: ObservableObject {
    @Published private(set) var jobs: [MacBatchJob] = []
    @Published var preset: MacBatchPreset = .balanced
    @Published var destination: URL = MacBatchDestination.defaultDirectory()
    @Published private(set) var isRunning = false
    @Published private(set) var isPreparing = false
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var finished = false
    /// 用户中途取消：任务收尾后回到配置页，而不是显示「压缩完成」
    private var cancelled = false
    @Published var errorMessage: String?

    private var runTask: Task<Void, Never>?
    /// 沙盒下用户选的文件要全程持有安全访问权，否则读时长/抽帧/压缩都会拿到空数据。
    /// key 用 job.id，value 是带 scope 的原始 URL（不能标准化，标准化会丢 scope）。
    private var scopedURLs: [UUID: URL] = [:]

    deinit {
        for url in scopedURLs.values { url.stopAccessingSecurityScopedResource() }
    }

    /// 总进度：已完成条数 + 当前条进度，均摊到总条数。
    var overallProgress: Double {
        guard !jobs.isEmpty else { return 0 }
        let done = jobs.filter { $0.status == .done || $0.status == .failed }.count
        var current: Double = 0
        if currentIndex >= 0, currentIndex < jobs.count, jobs[currentIndex].status == .compressing {
            current = jobs[currentIndex].progress
        }
        return Double(done) / Double(jobs.count) + current / Double(jobs.count)
    }

    var doneCount: Int { jobs.filter { $0.status == .done }.count }
    var failedCount: Int { jobs.filter { $0.status == .failed }.count }

    var totalOutputSize: Int64 { jobs.reduce(0) { $0 + $1.outputSize } }
    /// 只统计压缩成功条目的原始体积，用于汇总卡「压缩前 → 压缩后」对比，避免把失败/等待条目算进去虚高节省量。
    var totalSourceSizeOfDone: Int64 {
        jobs.filter { $0.status == .done }.reduce(0) { $0 + $1.fileSize }
    }

    // MARK: 导入

    /// 追加一批 URL：过滤非视频、按路径去重、异步读元信息。
    func add(urls: [URL]) async {
        let candidates = urls.filter { MacBatchCompressor.isVideoFile($0) }
        guard !candidates.isEmpty else {
            errorMessage = T("只支持拖入视频文件")
            return
        }
        isPreparing = true
        defer { isPreparing = false }

        let existing = Set(jobs.map { $0.sourceURL.path })
        var seen = existing
        for url in candidates {
            guard seen.insert(url.path).inserted else { continue }
            // 沙盒：拿到访问权并全程持有，绝不能对 URL 做 standardized（会丢 scope）
            _ = url.startAccessingSecurityScopedResource()
            let info = await MacBatchCompressor.inspect(url)
            var job = MacBatchJob(
                sourceURL: url,
                title: url.deletingPathExtension().lastPathComponent
            )
            job.duration = info.duration
            job.fileSize = info.size
            scopedURLs[job.id] = url
            jobs.append(job)
        }
        finished = false
    }

    func remove(id: UUID) {
        guard !isRunning else { return }
        scopedURLs[id]?.stopAccessingSecurityScopedResource()
        scopedURLs.removeValue(forKey: id)
        jobs.removeAll { $0.id == id }
    }

    func clearAll() {
        guard !isRunning else { return }
        for url in scopedURLs.values { url.stopAccessingSecurityScopedResource() }
        scopedURLs.removeAll()
        jobs.removeAll()
        currentIndex = -1
        finished = false
    }

    // MARK: 执行

    /// 串行压缩：逐条 await，单条失败记入结果并继续下一条，不中断整批。
    func start() {
        guard !jobs.isEmpty, !isRunning else { return }
        isRunning = true
        finished = false
        cancelled = false
        errorMessage = nil

        runTask = Task { [weak self] in
            guard let self else { return }
            let directory = self.destination
            let selectedPreset = self.preset
            // 沙盒：目标目录若是面板选的容器外路径，压缩期间要持有写权限
            let destScoped = directory.startAccessingSecurityScopedResource()
            defer { if destScoped { directory.stopAccessingSecurityScopedResource() } }

            for index in self.jobs.indices {
                if Task.isCancelled { break }
                // 上一轮已成功的不再重复压缩（取消后继续时只跑剩下的）
                if self.jobs[index].status == .done { continue }
                await MainActor.run {
                    self.currentIndex = index
                    self.jobs[index].status = .compressing
                    self.jobs[index].progress = 0
                    self.jobs[index].error = nil
                }

                let job = self.jobs[index]
                do {
                    let output = try await MacBatchCompressor.compress(
                        job: job,
                        preset: selectedPreset,
                        into: directory
                    ) { value in
                        Task { @MainActor in self.jobs[index].progress = value }
                    }
                    let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? NSNumber)?.int64Value ?? 0
                    await MainActor.run {
                        self.jobs[index].status = .done
                        self.jobs[index].progress = 1
                        self.jobs[index].outputURL = output
                        self.jobs[index].outputSize = size
                    }
                } catch {
                    if Task.isCancelled {
                        await MainActor.run { self.jobs[index].status = .waiting }
                        break
                    }
                    await MainActor.run {
                        self.jobs[index].status = .failed
                        self.jobs[index].error = error.localizedDescription
                    }
                }
            }

            await MainActor.run {
                self.isRunning = false
                self.currentIndex = -1
                self.finished = !self.cancelled
            }
        }
    }

    func cancel() {
        // 只发取消信号：等压缩任务自己退出并复位状态，避免旧任务还在收尾时就允许再次 start 造成并发。
        cancelled = true
        runTask?.cancel()
        runTask = nil
    }

    /// 在 Finder 里显示结果目录
    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([destination])
    }
}
