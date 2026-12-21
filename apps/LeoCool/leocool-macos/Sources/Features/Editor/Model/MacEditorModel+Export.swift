import AVFoundation
import AppKit
import CoreMedia
import SwiftUI
import UniformTypeIdentifiers
import LeogotoCoolKit

extension MacEditorModel {
    // MARK: - 存档 / 导出

    /// 把整项目现场（素材清单 + 片段表 + 播放状态）写回存档，最近编辑据此还原
    func persist() {
        // 还没载入完成时 clips 还是空的，此时写存档会把已有时间轴覆盖成空项目。
        // 单窗口切换项目会立即触发持久化，必须先等 load 把现场还原完。
        guard didLoad, !isLoading else { return }
        // V6.16：写存档前先按当前现场判断封面是否还有效。所有编辑操作末尾都会走到这里，
        // 时间轴被删空 / 素材被删光 / 源片全丢时封面一律跟着清掉（见 dropCoverIfSourceGone）。
        dropCoverIfSourceGone()
        guard !materials.isEmpty || !clips.isEmpty else {
            MacProjectStore.remove(projectID)
            return
        }
        let record = MacProjectRecord(
            id: projectID,
            title: title,
            createdAt: createdAt,
            updatedAt: Date(),
            materials: materials.map { material in
                MacProjectMaterialFile(
                    id: material.id,
                    fileName: storedFileName(for: material),
                    title: material.title,
                    duration: material.duration,
                    bookmark: material.bookmark
                )
            },
            clips: clips,
            isMuted: isMuted,
            currentTime: currentTime,
            zoomLevel: zoomLevel,
            filmAnchor: filmAnchorDuration,
            coverFileName: coverFileName,
            coverTime: coverTime
        )
        MacProjectStore.save(record)
    }

    func storedFileName(for material: MacProjectMaterial) -> String {
        let dir = MacProjectStore.directory(for: projectID).path
        let path = material.url.path
        if path.hasPrefix(dir + "/") {
            return material.url.lastPathComponent
        }
        return path
    }

    /// 导出画面/码率方案（V2.9.1）
    ///
    /// 以前用 `AVAssetExportPreset1280x720`，那是「固定码率档」：源码率再低也会按
    /// 720p 的高码率重灌一遍，于是 1080p 300MB 的片子导成 720p 反而 800MB。
    /// 现在码率跟着源码率走：目标码率 = 源码率 × (目标像素/源像素)^0.9，并且不超过源码率。
    func exportPlan(for quality: MacExportResolution,
                    frameRateChoice: MacExportFrameRate = .followSource,
                    bitrateChoice: MacExportBitrate = .recommended,
                    customMbps: Double = 0,
                    codecChoice: MacExportCodec? = nil) -> VideoExporter.ExportPlan {
        // 混着音频片段时，时间轴第一段可能是 MP3：尺寸 / 帧率 / 码率必须按第一段「视频」算
        let tracks = firstVideoTracks
        // 有任意片段旋转时，输出尺寸按旋转后的画布来（否则 90° 旋转仍会导成横屏 + 大黑边）
        let rotatedCanvas = clips.contains { $0.rotation != 0 || $0.hasCrop } ? canvasSize : nil
        let srcW = max(2, Int(rotatedCanvas?.width ?? tracks?.pixelSize.width ?? 1920))
        let srcH = max(2, Int(rotatedCanvas?.height ?? tracks?.pixelSize.height ?? 1080))
        let srcFps = max(24, min(60, tracks?.frameRate ?? 30))
        let srcKbps = tracks?.bitrateKbps ?? 0
        let srcCodec = tracks?.codec ?? "h264"
        // 面板里选了就按选的那一项导；没选（旧路径 / 内部兜底）跟随源片编码
        let targetCodec = codecChoice ?? MacExportCodec(sourceCodec: srcCodec)

        let targetShortSide = quality.targetShortSide ?? Double(min(srcW, srcH))
        let shortSide = Double(min(srcW, srcH))
        let scale = min(1, targetShortSide / shortSide)
        let even = { (value: Double) in max(2, Int((value / 2).rounded()) * 2) }
        let width = even(Double(srcW) * scale)
        let height = even(Double(srcH) * scale)

        // 源码率优先；拿不到就给一个按像素量的兜底值
        let baseKbps = srcKbps > 0 ? srcKbps : Double(width * height) / 1000.0
        let areaRatio = (Double(width * height)) / (Double(srcW * srcH))
        var kbps = baseKbps * pow(min(1, areaRatio), 0.9)
        kbps = min(kbps, baseKbps)          // 推荐档绝不比源更费
        kbps = max(kbps, 700)               // 太低会糊，兜个底
        if targetCodec == .h264 { kbps = min(kbps, 12_000) }
        // 源是 H.264、这次要导 HEVC：同画质大约只要七成码率，按这个折算才是真的更省空间。
        // 源本来就是 HEVC 就不再打折，免得 HEVC→HEVC 掉一代画质。
        if targetCodec == .hevc, srcCodec.lowercased() != "hevc" {
            kbps = max(700, kbps * 0.7)
        }

        // 用户手选的码率档：更低 / 更高 / 自定义（自定义按用户填的来，不再夹源码率）
        switch bitrateChoice {
        case .recommended:
            break
        case .lower:
            kbps = max(700, kbps * 0.6)
        case .higher:
            kbps = min(targetCodec == .h264 ? 20_000 : 30_000, kbps * 1.6)
        case .custom:
            let custom = customMbps > 0 ? customMbps : kbps / 1000
            kbps = min(targetCodec == .h264 ? 40_000 : 60_000, max(300, custom * 1000))
        }

        // 帧率只降不升：不插帧，选比源高的没有意义
        var fps = srcFps
        if case let .fps(value) = frameRateChoice, value > 0 {
            fps = min(srcFps, value)
        }

        return VideoExporter.ExportPlan(
            width: width,
            height: height,
            frameRate: fps,
            bitrate: Int(kbps * 1000),
            codec: targetCodec.coreValue
        )
    }

    /// 第一段带视频轨的素材：混剪里前面几段可能是 MP3，导视频时不能拿它当尺寸基准
    private var firstVideoMaterial: MacProjectMaterial? {
        clips.compactMap { $0.sourceID }.first { materialTracks[$0]?.videoTrack != nil }
            .flatMap { id in materials.first(where: { $0.id == id }) }
    }

    var firstVideoTracks: MaterialTracks? {
        guard let id = clips.compactMap({ $0.sourceID }).first(where: { materialTracks[$0]?.videoTrack != nil }) else {
            return nil
        }
        return materialTracks[id]
    }

    /// 源帧率（给帧率菜单列选项用）
    var sourceFrameRate: Double {
        let tracks = firstVideoTracks
        return max(24, min(120, tracks?.frameRate ?? 30))
    }

    /// 源片的像素尺寸（「导入视频参数」那一行用）
    var sourcePixelSize: CGSize {
        let tracks = firstVideoTracks
        return tracks?.pixelSize ?? CGSize(width: 1920, height: 1080)
    }

    /// 首页重命名后同步编辑页顶部标题
    func applyRenamedTitle(_ newTitle: String) {
        title = newTitle
    }

    /// 源片编码（h264 / hevc）
    var sourceCodec: String {
        let tracks = firstVideoTracks
        return tracks?.codec ?? "h264"
    }

    /// 源片编码的展示名
    var sourceCodecLabel: String {
        sourceCodec == "hevc" ? "HEVC" : "H.264"
    }

    /// 源片码率（Mbps）
    var sourceBitrateMbps: Double {
        let tracks = firstVideoTracks
        return (tracks?.bitrateKbps ?? 0) / 1000
    }

    /// 成片画布的短边（裁剪 / 旋转后跟源片不同，默认分辨率档要按它挑）
    var sourceShortSide: Double {
        guard clips.contains(where: { $0.rotation != 0 || $0.hasCrop }) else {
            return min(sourcePixelSize.width, sourcePixelSize.height)
        }
        return min(canvasSize.width, canvasSize.height)
    }

    /// 「默认配置成源片参数」用的分辨率档：1080 附近→1080p、720 附近→720p，其它（含竖屏/方形）→原始
    var sourceMatchingQuality: MacExportResolution {
        let short = sourceShortSide
        if abs(short - 1080) <= 60 { return .p1080 }
        if abs(short - 720) <= 60 { return .p720 }
        if abs(short - 480) <= 40 { return .p480 }
        return .original
    }

    /// 源片容器：.mov 就默认 MOV，其余默认 MP4
    var sourceFormat: MacExportFormat {
        let path = firstVideoMaterial?
            .url.path.lowercased() ?? ""
        return path.hasSuffix(".mov") ? .mov : .mp4
    }

    /// 打开导出面板时的默认配置：开启「保存导出参数」时沿用上次选择，否则回到源片参数
    func defaultExportOptions(title: String) -> MacExportOptions {
        var options = MacExportOptions.defaultOptions(title: title)
        guard !MacExportPrefs.savesSettings || !MacExportOptions.hasSavedChoices else {
            return options
        }
        options.quality = sourceMatchingQuality
        options.frameRate = .followSource
        options.bitrate = .recommended
        options.format = sourceFormat
        // 编码永远默认跟随源片：HEVC 源就用 HEVC，不把用户悄悄转成 H.264
        options.codec = MacExportCodec(sourceCodec: sourceCodec)
        return options
    }

    /// 推荐档的码率（kbps），给「自定义」输入框做默认值
    func recommendedBitrateMbps(for quality: MacExportResolution,
                                codec: MacExportCodec? = nil) -> Double {
        Double(exportPlan(for: quality, codecChoice: codec).bitrate) / 1_000_000
    }

    /// 导出面板的体积预估：直接用上面的码率方案 × 时长 + 128kbps 音轨，和实际产出基本一致
    func estimatedExportBytes(quality: MacExportResolution, duration: Double, options: MacExportOptions) -> Int64 {
        guard duration > 0 else { return 0 }
        let plan = exportPlan(for: quality,
                              frameRateChoice: options.frameRate,
                              bitrateChoice: options.bitrate,
                              customMbps: options.customMbps,
                              codecChoice: options.codec)
        // 「原始」档源码率本来就含音轨，再补 128kbps 会重复计算
        let audioKbps: Double = quality == .original ? 0 : 128
        let totalKbps = Double(plan.bitrate) / 1000 + audioKbps
        return Int64(totalKbps * 1000 * duration / 8)
    }

    /// 导出耗时预估（秒）：按「目标像素 × 帧率」折算硬件编码吞吐。
    /// 只有「原始」档且没有封面首帧要烧时才是换封装（几乎不耗时）；设了封面就要重编码，
    /// 哪怕分辨率选「原始」也得按编码吞吐算，否则 38 分钟的片子会报「约 8 秒」。
    func estimatedExportSeconds(quality: MacExportResolution, duration: Double, options: MacExportOptions) -> Double {
        guard duration > 0.1 else { return 0 }
        if quality == .original && effectiveCoverImage == nil {
            // 换封装基本是磁盘 IO：按约 80 MB/s 估
            let bytes = estimatedExportBytes(quality: .original, duration: duration, options: options)
            return max(1, Double(bytes) / 80_000_000 + 0.5)
        }
        let plan = exportPlan(for: quality,
                              frameRateChoice: options.frameRate,
                              bitrateChoice: options.bitrate,
                              customMbps: options.customMbps,
                              codecChoice: options.codec)
        let pixelsPerSecond = Double(plan.width) * Double(plan.height) * max(1, plan.frameRate)
        // 硬件编码吞吐约 260 MP/s（HEVC 慢一些，按 0.8 折算），另加 15% 解码 / 合成开销
        let throughput: Double = plan.codec == "hevc" ? 210_000_000 : 260_000_000
        let encodeSeconds = duration * pixelsPerSecond / throughput
        return max(1, encodeSeconds * 1.15 + 0.5)
    }

    /// 源视频总大小：只算时间轴上真正用到的素材，多素材项目按文件累加
    var sourceSizeBytes: Int64 {
        var seen = Set<UUID>()
        var total: Int64 = 0
        for clip in clips {
            guard let id = clip.sourceID, seen.insert(id).inserted else { continue }
            total += materialTracks[id]?.fileSize ?? 0
        }
        guard total == 0 else { return total }
        // 时间轴还没铺内容时退回全部素材，面板里仍能看到一个有意义的大小
        return materials.reduce(Int64(0)) { $0 + (materialTracks[$1.id]?.fileSize ?? 0) }
    }

    /// 导出降级链：音轨解不出来 → 无声重导；NV12 直读路径假报解码错 → 换逐帧合成重导。
    /// 只有逐帧合成也解不出来，才交给上层提示「跳过该片段」。
    func exportWithPlanOrSilentFallback(
        composition: AVMutableComposition,
        plan: VideoExporter.ExportPlan,
        fileType: AVFileType,
        artwork: Data?,
        coverFrame: CGImage?,
        segments: [CompositionSegment]? = nil,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws -> (URL, String?) {
        var repaired = false
        let recovery: @MainActor (ExportRecoveryInfo) -> Void = { _ in
            repaired = true
        }
        var notices: [String] = []

        let sourceKeys = Set(clips.compactMap { $0.sourceID?.uuidString })
        let skipFastPath = !sourceKeys.isDisjoint(with: unreliableFastPathSources)

        // 每一轮都从 0 渲染，但进度条不再往回跳：阶段说明负责讲清「为什么百分比停住了」
        func attempt(includeAudio: Bool, optimize: Bool, status: String?,
                     mix: VideoExporter.ExportAudioMix? = nil) async throws -> URL {
            // 用户已经点了取消：别再起下一轮渲染（否则取消后界面又从头开始跑，像没取消）
            if exportCancelToken.isCancelled { throw ExportError.cancelled }
            exportStatusText = status
            return try await VideoExporter.exportWithPlan(
                composition: composition,
                plan: plan,
                fileType: fileType,
                audioMix: mix,
                useTrackTransform: true,
                includeAudio: includeAudio,
                optimizeForSpeed: optimize,
                cancelToken: exportCancelToken,
                progressHandler: progress,
                recoveryHandler: recovery,
                artwork: artwork,
                coverFrame: coverFrame,
                segments: segments
            )
        }

        // A compressed AAC read can fail even when the PCM mixer can decode the track.
        func withAudio(optimize: Bool, status: String?) async throws -> URL {
            do {
                return try await attempt(includeAudio: true, optimize: optimize, status: status)
            } catch let failure as ExportError {
                guard case .audioDecodeFailed = failure,
                      let track = composition.tracks(withMediaType: .audio).first else { throw failure }
                let mix = AVMutableAudioMix()
                mix.inputParameters = [AVMutableAudioMixInputParameters(track: track)]
                return try await attempt(includeAudio: true, optimize: optimize, status: status,
                                         mix: VideoExporter.ExportAudioMix(mix))
            }
        }

        let silentStatus = T("音轨无法解码，正在重新导出无声版本…")
        var url: URL?
        do {
            url = try await withAudio(optimize: !skipFastPath, status: nil)
        } catch ExportError.audioDecodeFailed(let reason) {
            url = try await attempt(includeAudio: false, optimize: !skipFastPath, status: silentStatus)
            notices.append(T("源文件音轨无法解码（{1}），本片已跳过音频导出为无声版本", reason))
        } catch ExportError.videoDecodeFailed(let position, let detail, let canRetrySlow) {
            // 只有「快路径」才值得换条路重来：NV12 直读遇到个别 GOP 会把整段判成不可解，
            // 同一文件逐帧合成能正常解。已经在逐帧合成了还报错，重试同一条路只会白跑一遍。
            guard canRetrySlow else {
                throw ExportError.videoDecodeFailed(position: position, detail: detail, canRetrySlow: false)
            }
            repaired = false
            // 记下这个素材：下次不用再拿快路径试错
            unreliableFastPathSources.formUnion(sourceKeys)
            UserDefaults.standard.set(Array(unreliableFastPathSources), forKey: MacEditorModel.fastPathBlacklistKey)
            do {
                url = try await withAudio(optimize: false,
                                        status: T("正在以兼容模式重新渲染…"))
                // 换成能解出画面的读取方式重导成功，对用户来说就是「损坏画面被修复了」
                repaired = true
            } catch ExportError.audioDecodeFailed(let reason) {
                url = try await attempt(includeAudio: false, optimize: false, status: silentStatus)
                notices.append(T("源文件音轨无法解码（{1}），本片已跳过音频导出为无声版本", reason))
            }
        }

        if repaired {
            notices.insert(T("已修复少量损坏画面"), at: 0)
        }
        guard let url else { throw ExportError.exportFailed("导出没有产出文件") }
        return (url, notices.isEmpty ? nil : notices.joined(separator: "\n"))
    }

    /// 从整条合成里只抽音轨：用户在下拉里选 M4A 时，视频项目也只导声音
    static func audioOnlyComposition(from composition: AVMutableComposition) -> AVMutableComposition {
        let output = AVMutableComposition()
        for track in composition.tracks(withMediaType: .audio) {
            guard let copy = output.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { continue }
            let range = CMTimeRange(start: .zero, duration: track.timeRange.duration)
            try? copy.insertTimeRange(range, of: track, at: .zero)
        }
        return output
    }

    /// 时间轴上所有视频片段的原素材名（按时间轴顺序、去重）。
    /// 导出标题选择器用；纯音频素材不进入列表。
    var timelineVideoTitles: [String] {
        let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "aac", "aiff", "aif", "flac", "caf"]
        var seen = Set<String>()
        var titles: [String] = []

        for clip in clips {
            guard let sourceID = clip.sourceID ?? materials.first?.id,
                  let material = material(id: sourceID) else { continue }

            // 已载入轨道时以视频轨为准；源文件缺失时按扩展名兜底，避免把音频当成视频
            if let tracks = materialTracks[sourceID] {
                if tracks.videoTrack == nil { continue }
            } else if audioExtensions.contains(material.url.pathExtension.lowercased()) {
                continue
            }

            let title = material.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, seen.insert(title).inserted else { continue }
            titles.append(title)
        }
        return titles
    }

    /// 时间轴上到底有没有声音：没有音轨的素材（静音片、截屏录像）导出时
    /// 不能把「音频导出」当成必成项，否则整个导出会以「没有可导出的音轨」失败。
    var hasExportableAudio: Bool {
        !makeComposition().composition.tracks(withMediaType: .audio).isEmpty
    }

    /// 纯音频时间轴：逐段全是音频素材，成片直接出 .m4a
    var isAudioOnlyTimeline: Bool {
        let ids = clips.compactMap { $0.sourceID }
        guard !ids.isEmpty else { return false }
        return ids.allSatisfy { materialTracks[$0]?.videoTrack == nil }
    }

    /// 导出纯音频（.m4a）：AppleM4A 预设锁死码率/采样率，做不到用户在下拉里选的那一档，
    /// 这里走 AVAssetReader + AVAssetWriter 用 AAC 重编码，码率和采样率才真的生效
    func exportAudioOnly(composition: AVMutableComposition,
                         bitrate: MacAudioExportBitrate = .k192,
                         sampleRate: MacAudioExportSampleRate = .hz44100,
                         format: MacAudioExportFormat = .m4a,
                         progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        guard let track = composition.tracks(withMediaType: .audio).first else {
            throw ExportError.exportFailed(T("时间轴里没有可导出的音轨"))
        }
        let duration = composition.duration.seconds
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlay-export-\(UUID().uuidString).m4a")
        try? FileManager.default.removeItem(at: outputURL)

        let reader = try AVAssetReader(asset: composition)
        let readerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate.rawValue,
            AVNumberOfChannelsKey: 2
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: readerSettings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? ExportError.exportFailed("音频读取失败")
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate.rawValue,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: bitrate.rawValue * 1000
        ])
        writerInput.expectsMediaDataInRealTime = false
        writer.add(writerInput)
        guard writer.startWriting() else {
            throw writer.error ?? ExportError.exportFailed("音频写入失败")
        }
        writer.startSession(atSourceTime: .zero)

        // 老工程用 continuation + 后台 dispatch 队列回填，Swift 结构化并发下用轮询更省心：
        // 读一帧塞一帧，主线程只负责更新进度，不阻塞 UI
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                writer.cancelWriting()
                throw ExportError.exportFailed("已取消")
            }
            while !writerInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            writerInput.append(buffer)
            let secs = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            if duration > 0 {
                progress(min(0.99, max(0, secs / duration)))
            }
        }

        if reader.status == .failed {
            writer.cancelWriting()
            throw reader.error ?? ExportError.exportFailed("音频读取失败")
        }
        writerInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? ExportError.exportFailed("音频导出失败")
        }
        let finalURL = try await formattedAudioURL(fromM4A: outputURL, format: format)
        progress(1)
        return finalURL
    }

    /// 只导音频（导出页「音频导出」单独勾选时走这里）：按用户选的码率 / 采样率重编码
    func exportAudio(bitrate: MacAudioExportBitrate,
                     sampleRate: MacAudioExportSampleRate,
                     format: MacAudioExportFormat = .m4a) async -> URL? {
        guard !clips.isEmpty else { return nil }
        isExporting = true
        exportCancelled = false
        exportProgress = 0
        exportStatusText = T("正在导出音频…")
        errorMessage = nil
        defer {
            isExporting = false
            exportStatusText = nil
        }
        do {
            let built = makeComposition()
            guard !built.composition.tracks(withMediaType: .audio).isEmpty else {
                errorMessage = T("时间轴里没有可导出的音轨")
                return nil
            }
            let url = try await exportAudioOnly(
                composition: built.composition,
                bitrate: bitrate,
                sampleRate: sampleRate,
                format: format,
                progress: { [weak self] value in self?.exportProgress = value }
            )
            exportProgress = 1
            return url
        } catch {
            if Task.isCancelled {
                exportCancelled = true
                return nil
            }
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// 时间轴没有音轨时导出等长静音音频：直接写 AAC，不落巨大的 PCM 临时文件
    func exportSilentAudio(bitrate: MacAudioExportBitrate,
                           sampleRate: MacAudioExportSampleRate,
                           duration: TimeInterval,
                           format: MacAudioExportFormat = .m4a) async -> URL? {
        guard !clips.isEmpty, duration > 0.1 else { return nil }
        isExporting = true
        exportCancelled = false
        exportProgress = 0
        exportStatusText = T("正在导出静音音频…")
        errorMessage = nil
        defer {
            isExporting = false
            exportStatusText = nil
        }
        do {
            let url = try await writeSilentM4A(duration: duration,
                                               bitrate: bitrate,
                                               sampleRate: sampleRate,
                                               exportFormat: format,
                                               progress: { [weak self] value in self?.exportProgress = value })
            exportProgress = 1
            return url
        } catch {
            if Task.isCancelled {
                exportCancelled = true
                return nil
            }
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// 按秒切块生成 PCM 静音样本，交给 AVAssetWriter 编码成 AAC。
    /// 全程流式，1 小时的项目也不会先把几 GB 的静音 WAV 写到磁盘。
    private func writeSilentM4A(duration: TimeInterval,
                                bitrate: MacAudioExportBitrate,
                                sampleRate: MacAudioExportSampleRate,
                                exportFormat: MacAudioExportFormat,
                                progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let sr = sampleRate.rawValue
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeogotoPlay-silent-\(UUID().uuidString).m4a")
        try? FileManager.default.removeItem(at: outputURL)

        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sr),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        let fmtStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        )
        guard fmtStatus == noErr, let format else {
            throw ExportError.exportFailed("静音音频格式创建失败")
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sr,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: bitrate.rawValue * 1000
        ])
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else {
            throw ExportError.exportFailed("静音音频写入器不可用")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? ExportError.exportFailed("静音音频写入失败")
        }
        writer.startSession(atSourceTime: .zero)

        let totalFrames = Int64((duration * Double(sr)).rounded())
        let chunkFrames = sr
        var written: Int64 = 0
        while written < totalFrames {
            if Task.isCancelled {
                input.markAsFinished()
                writer.cancelWriting()
                throw ExportError.exportFailed("已取消")
            }
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            let frames = Int(min(Int64(chunkFrames), totalFrames - written))
            guard let sample = makeSilentSampleBuffer(format: format,
                                                      frames: frames,
                                                      sampleRate: sr,
                                                      presentationTime: CMTime(value: written,
                                                                               timescale: CMTimeScale(sr))) else {
                writer.cancelWriting()
                throw ExportError.exportFailed("静音音频样本创建失败")
            }
            guard input.append(sample) else {
                writer.cancelWriting()
                throw writer.error ?? ExportError.exportFailed("静音音频写入失败")
            }
            written += Int64(frames)
            progress(min(0.99, Double(written) / Double(totalFrames)))
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? ExportError.exportFailed("静音音频导出失败")
        }
        let finalURL = try await formattedAudioURL(fromM4A: outputURL, format: exportFormat)
        progress(1)
        return finalURL
    }

    /// 编码结果先落在 M4A 里（AVAssetWriter 只认这个容器）；用户选裸 AAC 时，
    /// 再把 M4A 里的 AAC 包重新封成 ADTS，得到后缀 .aac 的通用音频文件。
    private func formattedAudioURL(fromM4A m4a: URL,
                                   format: MacAudioExportFormat) async throws -> URL {
        guard format.usesADTS else { return m4a }
        let aac = m4a.deletingPathExtension().appendingPathExtension("aac")
        try? FileManager.default.removeItem(at: aac)
        try await Task.detached(priority: .userInitiated) {
            try Self.writeADTS(fromM4A: m4a, to: aac)
        }.value
        try? FileManager.default.removeItem(at: m4a)
        return aac
    }

    /// M4A（AAC）→ ADTS（.aac）。只搬封装、不重编码，所以音质、码率都和 M4A 一致。
    /// ADTS 每帧自带 7 字节头，帧长 = 头 + 原始 AAC 包长度。
    nonisolated private static func writeADTS(fromM4A source: URL, to destination: URL) throws {
        let asset = AVURLAsset(url: source)
        guard let track = asset.tracks(withMediaType: .audio).first else {
            throw ExportError.exportFailed("没有可转换的音轨")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? ExportError.exportFailed("AAC 读取失败")
        }

        guard let rawFormat = track.formatDescriptions.first,
              let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(rawFormat as! CMFormatDescription) else {
            throw ExportError.exportFailed("AAC 格式信息不可用")
        }
        let asbd = asbdPointer.pointee
        let sampleRate = Int(asbd.mSampleRate.rounded())
        let channels = Int(asbd.mChannelsPerFrame)
        let frequencyIndex = adtsFrequencyIndex(sampleRate)
        guard let frequencyIndex else {
            throw ExportError.exportFailed("这个采样率不支持 AAC 封装")
        }

        FileManager.default.createFile(atPath: destination.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: destination) else {
            throw ExportError.exportFailed("无法写入 AAC 文件")
        }
        defer { try? handle.close() }

        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var lengthAtOffset = 0
            var totalLength = 0
            var pointer: UnsafeMutablePointer<Int8>?
            let pointerStatus = CMBlockBufferGetDataPointer(block,
                                                            atOffset: 0,
                                                            lengthAtOffsetOut: &lengthAtOffset,
                                                            totalLengthOut: &totalLength,
                                                            dataPointerOut: &pointer)
            guard pointerStatus == kCMBlockBufferNoErr, let pointer else {
                throw ExportError.exportFailed("AAC 数据读取失败")
            }

            var sizeCount = 0
            _ = CMSampleBufferGetSampleSizeArray(sample,
                                                 entryCount: 0,
                                                 arrayToFill: nil,
                                                 entriesNeededOut: &sizeCount)
            var sizes = [Int](repeating: 0, count: sizeCount)
            if sizeCount > 0 {
                _ = sizes.withUnsafeMutableBufferPointer { buffer in
                    CMSampleBufferGetSampleSizeArray(sample,
                                                     entryCount: sizeCount,
                                                     arrayToFill: buffer.baseAddress,
                                                     entriesNeededOut: &sizeCount)
                }
            } else {
                sizes = [totalLength]
            }

            var offset = 0
            for size in sizes.prefix(sizeCount > 0 ? sizeCount : 1) {
                guard size > 0, offset + size <= totalLength else { break }
                let header = adtsHeader(payloadLength: size,
                                        frequencyIndex: frequencyIndex,
                                        channels: channels)
                try handle.write(contentsOf: header)
                try handle.write(contentsOf: Data(bytes: pointer + offset, count: size))
                offset += size
            }
        }

        if reader.status == .failed {
            throw reader.error ?? ExportError.exportFailed("AAC 读取失败")
        }
    }

    nonisolated private static func adtsFrequencyIndex(_ sampleRate: Int) -> Int? {
        [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
            .firstIndex(of: sampleRate)
    }

    nonisolated private static func adtsHeader(payloadLength: Int,
                                               frequencyIndex: Int,
                                               channels: Int) -> Data {
        let frameLength = payloadLength + 7
        // MPEG-4 / Layer 0 / 无 CRC / AAC LC（profile = 1）
        let profile = 1
        var bytes = [UInt8](repeating: 0, count: 7)
        bytes[0] = 0xFF
        bytes[1] = 0xF1
        bytes[2] = UInt8((profile << 6) | (frequencyIndex << 2) | ((channels >> 2) & 0x01))
        bytes[3] = UInt8(((channels & 0x03) << 6) | ((frameLength >> 11) & 0x1F))
        bytes[4] = UInt8((frameLength >> 3) & 0xFF)
        bytes[5] = UInt8(((frameLength & 0x07) << 5) | 0x1F)
        bytes[6] = 0xFC
        return Data(bytes)
    }

    private func makeSilentSampleBuffer(format: CMAudioFormatDescription,
                                       frames: Int,
                                       sampleRate: Int,
                                       presentationTime: CMTime) -> CMSampleBuffer? {
        let byteCount = frames * 4
        var block: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &block
        )
        guard blockStatus == kCMBlockBufferNoErr, let block else { return nil }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)

        var sample: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: frames,
            presentationTimeStamp: presentationTime,
            packetDescriptions: nil,
            sampleBufferOut: &sample
        )
        guard status == noErr else { return nil }
        return sample
    }

    /// 取消当前导出：置位令牌，Core 的循环下一帧就会抛 .cancelled
    func cancelExport() {
        guard isExporting else { return }
        exportCancelToken.cancel()
        exportStatusText = T("正在取消导出…")
    }

    /// 取消成功的统一收尾：不报错、不留在 100%，让进度框自己关掉
    private func markExportCancelled() {
        exportCancelled = true
        exportStatusText = nil
        exportNotice = nil
        errorMessage = nil
    }

    func export(quality: MacExportResolution = .p1080,
                fileType: AVFileType = .mp4,
                options: MacExportOptions? = nil,
                excludingClipID: UUID? = nil) async -> URL? {
        guard !clips.isEmpty, outputDuration > 0.1 else {
            errorMessage = T("时间轴里没有可导出的片段")
            return nil
        }
        guard !isExporting else { return nil }
        // 链接模式：原文件被移走 / 删掉时合成是空的，宁可先拦住也不要导出一个空片
        refreshMissingMaterials()
        guard !hasMissingFootage else {
            errorMessage = T("有素材的原文件已被移动或删除，恢复后才能导出")
            return nil
        }

        isExporting = true
        exportCancelToken.reset()
        exportProgress = 0
        exportNotice = nil
        exportStatusText = nil
        exportCancelled = false
        pendingExportFailure = nil
        defer {
            isExporting = false
            exportStatusText = nil
        }

        let needed = Set(clips.filter { $0.id != excludingClipID }.compactMap { $0.sourceID ?? materials.first?.id })
        do {
            for (id, media) in decoding where needed.contains(id) {
                try await media.waitForProxy(cancelled: { self.exportCancelled }) { progress in
                    self.exportStatusText = T("准备中…") + " \(Int(progress * 100))%"
                }
            }
            // Rebuild the player too. Once adopted, these proxies leave decoding
            // and play() can no longer detect that its item references the source.
            if decoding.values.contains(where: { $0.proxy != nil }) {
                rebuildComposition(preserveTime: currentTime)
            }
            exportStatusText = nil
        } catch {
            if !(error is CancellationError) { errorMessage = error.localizedDescription }
            return nil
        }

        // 封面海报：设过封面就用它，没设过就沿用首页卡片上那张（首条素材首帧），
        // 导出时写进容器，Finder / 播放器里看到的才是用户在这里看到的那张图
        let artwork = coverArtworkData()
        // 封面除了写进容器元数据，还要当成成片第一帧：QuickTime / 手机相册 / 微信 / 平台取的都是画面第一帧，
        // 只写 covr 时那些地方根本看不到封面。
        // 但封面帧不经过逐段裁剪 / 旋转，带裁剪时塞进片头会让前 0.5 秒露出未裁剪的整幅画面，
        // 因此只在用户真正设过封面、且时间轴没有裁剪时才替换首帧；默认缩略图不再顶掉真实首帧。
        let coverFrame: CGImage? = {
            guard coverFileName != nil, !hasAnyCrop else { return nil }
            return artwork == nil ? nil : coverPosterCGImage()
        }()
        let built = makeComposition(includeAudio: !isMuted, excludingClipID: excludingClipID)
        guard built.total > 0.1 else {
            errorMessage = T("时间轴里没有可导出的片段")
            return nil
        }
        // V2.10.0：多段素材尺寸 / 方向不一致时按段等比适配（和预览同一套几何）
        let segments: [CompositionSegment]? = {
            let all = compositionSegments(excludingClipID: excludingClipID)
            return VideoGeometry.needsPerSegmentFit(all) ? all : nil
        }()
        let plan = exportPlan(for: quality,
                              frameRateChoice: options?.frameRate ?? .followSource,
                              bitrateChoice: options?.bitrate ?? .recommended,
                              customMbps: options?.customMbps ?? 0,
                              codecChoice: options?.codec)
        // 降级重导会从 0 再来一遍；进度条只许前进，别让用户以为任务被打回原点
        let progress: @MainActor (Double) -> Void = { [weak self] value in
            guard let self else { return }
            self.exportProgress = max(self.exportProgress, value)
        }
        // 纯音频时间轴：没有视频轨，走「只导音频」的路径（按用户选的容器），
        // 不去硬拼一段黑屏视频——那样既慢又白白占体积
        if built.composition.tracks(withMediaType: .video).isEmpty {
            do {
                guard !built.composition.tracks(withMediaType: .audio).isEmpty else {
                    errorMessage = T("时间轴里没有可导出的音轨")
                    return nil
                }
                let url = try await exportAudioOnly(
                    composition: built.composition,
                    format: options?.audioFormat ?? .m4a,
                    progress: progress
                )
                if exportCancelToken.isCancelled {
                    try? FileManager.default.removeItem(at: url)
                    throw ExportError.cancelled
                }
                exportedURL = url
                return url
            } catch ExportError.cancelled {
                markExportCancelled()
                return nil
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        }
        do {
            let url: URL
            if quality == .original && coverFrame == nil && segments == nil {
                // 原始：不重编码，换封装即可（体积≈源、最快）；素材编码混着来时退回重编码
                do {
                    url = try await VideoExporter.exportPassthrough(
                        composition: built.composition,
                        fileType: fileType,
                        cancelToken: exportCancelToken,
                        progressHandler: progress,
                        artwork: artwork
                    )
                } catch ExportError.cancelled {
                    // 取消不是「不支持原样导出」，不能拿去走重编码兜底，否则取消后又会从头导一遍
                    throw ExportError.cancelled
                } catch {
                    let result = try await exportWithPlanOrSilentFallback(
                        composition: built.composition,
                        plan: plan,
                        fileType: fileType,
                        artwork: artwork,
                        coverFrame: coverFrame,
                        segments: segments,
                        progress: progress
                    )
                    url = result.0
                    exportNotice = result.1
                }
            } else {
                let result = try await exportWithPlanOrSilentFallback(
                    composition: built.composition,
                    plan: plan,
                    fileType: fileType,
                    artwork: artwork,
                    coverFrame: coverFrame,
                    segments: segments,
                    progress: progress
                )
                url = result.0
                exportNotice = result.1
            }
            // 取消来得比最后一帧晚：文件已经写完了也别当成功交给上层
            if exportCancelToken.isCancelled {
                try? FileManager.default.removeItem(at: url)
                throw ExportError.cancelled
            }
            let expected = built.total
            let actual = (try? await AVURLAsset(url: url).load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            if expected > 1, actual > 0, actual < expected - max(2.0, expected * 0.005) {
                // 以前这里静默返回：文件短了也照样上报成功，用户只看到「30 分钟导成 5 分钟」。
                try? FileManager.default.removeItem(at: url)
                errorMessage = T("导出结果只有 {1}，时间轴是 {2}，已停止保存。多为源文件轨道数据不完整（容器时长与实际轨道不符），请重新导入或换一个源文件",
                                 actual.timecode, expected.timecode)
                return nil
            }
            exportedURL = url
            return url
        } catch ExportError.cancelled {
            // 用户点了「取消导出」：静默收尾，别弹「导出失败」
            markExportCancelled()
            return nil
        } catch is CancellationError {
            // Task 被取消时，await 中途可能直接抛 CancellationError，同样按「用户取消」处理
            markExportCancelled()
            return nil
        } catch ExportError.videoDecodeFailed(let position, _, _) {
            // 自动恢复也救不回来：记下位置和对应片段，弹框里让用户选择跳过该片段重导
            let mapped = clip(atCompositionTime: position, excludingClipID: excludingClipID)
            pendingExportFailure = MacExportFailure(position: position,
                                                    clipIndex: mapped?.index,
                                                    clipID: mapped?.clip.id)
            if let mapped {
                errorMessage = T("第 {1} 段在 {2} 处无法解码，已停止导出。可以跳过该片段后继续导出。",
                                 mapped.index + 1, position.timecode)
            } else {
                errorMessage = T("导出在 {1} 处遇到无法解码的画面，已停止导出。", position.timecode)
            }
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func observePlayer() {
        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            Task { @MainActor in
                guard seconds.isFinite, !self.isRebuildingPlayer else { return }
                self.currentTime = min(max(0, seconds), self.outputDuration)
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.isPlaying = false
                self.currentTime = self.outputDuration
            }
        }
    }
}
