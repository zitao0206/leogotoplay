import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
@preconcurrency import Speech
import SwiftUI
import Vision

// MARK: - 数据

enum MacTextExtractPrefs {
    static let framesKey = "text.extract.frames"
    static let speechKey = "text.extract.speech"
    /// 结果是否去掉重复文字（相同内容只留第一次出现）
    static let dedupeKey = "text.extract.dedupe"
}

struct MacExtractedLine: Identifiable {
    enum Source {
        case screen
        case speech

        var title: String {
            switch self {
            case .screen: return T("画面文字")
            case .speech: return T("语音转写")
            }
        }
    }

    let id = UUID()
    var start: Double
    var end: Double
    var text: String
    var source: Source

    var timeLabel: String {
        func stamp(_ value: Double) -> String {
            let total = Int(value)
            let m = total / 60
            let s = total % 60
            return String(format: "%02d:%02d", m, s)
        }
        return "\(stamp(start)) – \(stamp(end))"
    }
}

struct MacTextExtractResult {
    var lines: [MacExtractedLine]
    var warnings: [String]

    var plainText: String { lines.map(\.text).joined(separator: "\n") }
    var screenCount: Int { lines.filter { $0.source == .screen }.count }
    var speechCount: Int { lines.filter { $0.source == .speech }.count }

    /// 带时间码的 txt，导出用
    var stampedText: String {
        lines.map { "[\($0.timeLabel)] \($0.source.title) \($0.text)" }.joined(separator: "\n")
    }
}

enum MacTextExtractError: LocalizedError {
    case noVideoTrack
    case noAudioTrack
    case speechUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return T("这个视频没有可识别的画面轨道")
        case .noAudioTrack: return T("这个视频没有音轨，无法做声音转文字")
        case .speechUnavailable(let reason): return T("语音识别不可用：{1}", reason)
        }
    }
}

// MARK: - 提取器

enum MacTextExtractor {

    // MARK: 估时

    /// V6.50：Intel Mac 上 Vision 精确模式单帧约 0.5 秒，1 秒采样约等于 0.5×时长；
    /// 语音识别服务不接受多路并发（2/3 路都会报 209），只能串行切片，约 0.65×时长。
    /// 两项同时跑取较长的那段，不再相加。
    static func estimate(duration: Double, includeScreen: Bool, includeSpeech: Bool) -> TimeInterval {
        var screen: TimeInterval = 0
        var speech: TimeInterval = 0
        if includeScreen { screen = duration * 0.5 }
        if includeSpeech { speech = duration * 0.65 }
        return max(3, 1.5 + max(screen, speech))
    }

    static func estimateLabel(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return T("约 {1} 秒", total) }
        let m = total / 60
        let r = total % 60
        return r == 0 ? T("约 {1} 分钟", m) : T("约 {1} 分 {2} 秒", m, r)
    }

    // MARK: 主流程

    static func run(
        url: URL,
        includeScreen: Bool,
        includeSpeech: Bool,
        dedupeText: Bool = false,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> MacTextExtractResult {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let startedAt = Date()
        defer { debugLog(String(format: "run total %.1fs", Date().timeIntervalSince(startedAt))) }

        let framesTotal = includeScreen ? max(1, Int(duration / 1.0)) : 0
        let speechChunks = includeSpeech ? max(1, Int(ceil(duration / 30.0))) : 0
        let screenWeight = includeScreen ? (includeSpeech ? 0.35 : 1.0) : 0.0
        let speechWeight = includeSpeech ? (includeScreen ? 0.65 : 1.0) : 0.0

        var lines: [MacExtractedLine] = []
        var warnings: [String] = []

        // V6.50：画面 OCR 和语音转写互不依赖，之前是串行跑，总耗时等于两段相加。
        // 现在同时起跑，长视频（尤其画面文字 + 语音都要）整体耗时基本取较长的那一段。
        let speechTask: Task<[MacExtractedLine], Error>? = includeSpeech
            ? Task {
                try await speechLines(url: url, duration: duration, chunks: speechChunks) { value in
                    onProgress(screenWeight + value * speechWeight, T("正在转写声音"))
                }
            }
            : nil

        if includeScreen {
            let screen = try await screenLines(url: url, duration: duration, total: framesTotal) { value in
                onProgress(value * screenWeight, T("正在识别画面文字"))
            }
            lines.append(contentsOf: screen)
        }

        if let speechTask {
            do {
                let speech = try await speechTask.value
                lines.append(contentsOf: speech)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // 语音失败不推翻画面文字的结果
                warnings.append(error.localizedDescription)
            }
        }

        lines.sort { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        if dedupeText {
            lines = deduped(lines)
        }
        onProgress(1.0, T("提取完成"))
        return MacTextExtractResult(lines: lines, warnings: warnings)
    }

    /// 去掉重复文字：按「去掉空白与标点、转小写」比较，相同内容只保留第一次出现的那条，
    /// 位置和时间码都沿用第一次，避免同一句字幕/同一段话反复出现。
    private static func deduped(_ lines: [MacExtractedLine]) -> [MacExtractedLine] {
        var seen = Set<String>()
        var result: [MacExtractedLine] = []
        for line in lines {
            let key = normalizedKey(line.text)
            guard !key.isEmpty else { result.append(line); continue }
            if seen.insert(key).inserted {
                result.append(line)
            }
        }
        return result
    }

    private static func normalizedKey(_ text: String) -> String {
        let dropped = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
        let scalars = text.lowercased().unicodeScalars.filter { !dropped.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }

    // MARK: 画面文字

    private static func screenLines(
        url: URL,
        duration: Double,
        total: Int,
        onProgress: @escaping (Double) -> Void
    ) async throws -> [MacExtractedLine] {
        let asset = AVURLAsset(url: url)
        guard let track = (try? await asset.loadTracks(withMediaType: .video))?.first else {
            throw MacTextExtractError.noVideoTrack
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
        )
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? MacTextExtractError.noVideoTrack
        }

        let orientation = videoOrientation(for: (try? await track.load(.preferredTransform)) ?? .identity)
        // V6.50：0.5 秒一帧会让 Vision 一直追不上播放进度；1 秒一帧足够覆盖正常字幕
        //（字幕通常停留 1.5 秒以上），OCR 次数直接减半。
        let step = 1.0
        var nextSampleTime = 0.0
        var processed = 0

        // V6.50：Vision 单帧 OCR 很吃 CPU，逐帧串行会把长视频拖到和时长一个量级。
        // 这里把采样帧丢进最多 4 个并发任务，读帧仍按顺序走 AVAssetReader，
        // 只保留有限帧在内存里，避免 4K 长视频把内存打满。
        let maxConcurrent = 4
        var frames: [(time: Double, text: String)] = []
        let startedAt = Date()

        await withTaskGroup(of: (Double, String).self) { group in
            var inFlight = 0

            func drainOne() async {
                guard let next = await group.next() else { return }
                inFlight -= 1
                frames.append((next.0, next.1))
                processed += 1
                onProgress(Double(processed) / Double(max(total, 1)))
            }

            while let sample = output.copyNextSampleBuffer() {
                if Task.isCancelled {
                    reader.cancelReading()
                    group.cancelAll()
                    return
                }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard time + 0.001 >= nextSampleTime else { continue }
                nextSampleTime = time + step

                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                group.addTask {
                    (time, autoreleasepool { recognize(in: pixelBuffer, orientation: orientation) })
                }
                inFlight += 1
                if inFlight >= maxConcurrent {
                    await drainOne()
                }
            }
            while inFlight > 0 {
                await drainOne()
            }
        }

        if Task.isCancelled {
            reader.cancelReading()
            throw CancellationError()
        }
        if reader.status == .failed, let error = reader.error {
            throw error
        }

        debugLog(String(format: "screen done ocr=%d frames=%d in %.1fs", processed, frames.count, Date().timeIntervalSince(startedAt)))
        // 并发只影响识别顺序，合并仍按时间顺序做，保证同一句字幕的起止时间正确
        frames.sort { $0.time < $1.time }
        var lines: [MacExtractedLine] = []
        for frame in frames {
            guard !frame.text.isEmpty else { continue }
            if var last = lines.last, nearlySame(last.text, frame.text) {
                // 同一句字幕连续出现（OCR 会抖一两个字）：留更完整的那句，只延长结束时间
                if normalize(frame.text).count > normalize(last.text).count { last.text = frame.text }
                last.end = min(duration, frame.time + step)
                lines[lines.count - 1] = last
            } else {
                lines.append(MacExtractedLine(start: frame.time, end: min(duration, frame.time + step), text: frame.text, source: .screen))
            }
        }
        return lines
    }

    private static func recognize(in pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        // V6.50：4K 画面在 2000px 以内就够 OCR 认字幕，继续按原分辨率跑只会白白多花几倍时间。
        // Vision 直接吃 CIImage，缩放交给 Core Image，最后才栅格化，省掉一次整帧拷贝。
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let maxSide = max(image.extent.width, image.extent.height)
        let maxOCRWidth: CGFloat = 2000
        let scale = maxSide > maxOCRWidth ? maxOCRWidth / maxSide : 1
        let scaled = scale < 1
            ? image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : image

        let handler = VNImageRequestHandler(ciImage: scaled, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }

        let observations = (request.results ?? []).sorted { lhs, rhs in
            lhs.boundingBox.midY > rhs.boundingBox.midY
        }
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func videoOrientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        let radians = atan2(transform.b, transform.a)
        let degrees = Int((radians * 180 / .pi).rounded())
        switch ((degrees % 360) + 360) % 360 {
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return .up
        }
    }

    /// 连续字幕的抖动容忍：长度差 ≤ 3 且编辑距离 ≤ 2 视为同一句
    private static func nearlySame(_ lhs: String, _ rhs: String) -> Bool {
        let a = normalize(lhs)
        let b = normalize(rhs)
        if a == b { return true }
        let la = a.count
        let lb = b.count
        // 字幕逐字浮现：短句整段落在长句里，也算同一句
        if min(la, lb) >= 4, abs(la - lb) > 3 {
            return la > lb ? a.contains(b) : b.contains(a)
        }
        guard abs(la - lb) <= 3, min(la, lb) >= 4 else { return false }
        return editDistance(a, b, limit: 2) <= 2
    }

    private static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let lhs = Array(a)
        let rhs = Array(b)
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }
        var previous = Array(0...rhs.count)
        var current = [Int](repeating: 0, count: rhs.count + 1)
        for i in 1...lhs.count {
            current[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            if current.min() ?? 0 > limit { return limit + 1 }
            previous = current
        }
        return previous[rhs.count]
    }

    private static func normalize(_ text: String) -> String {
        text
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{3000}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    // MARK: 声音转文字

    private static func speechLines(
        url: URL,
        duration: Double,
        chunks: Int,
        onProgress: @escaping (Double) -> Void
    ) async throws -> [MacExtractedLine] {
        guard await requestSpeechPermission() else {
            throw MacTextExtractError.speechUnavailable(T("系统里没有允许语音识别（可在 系统设置 › 隐私与安全性 › 语音识别 里打开）"))
        }
        let candidates = speechCandidates()
        guard let first = candidates.first else {
            throw MacTextExtractError.speechUnavailable(T("当前机器没有可用的语音识别语种"))
        }
        debugLog("candidates \(candidates.map { "\($0.recognizer.locale.identifier) onDevice=\($0.onDevice)" }.joined(separator: ", "))")

        let asset = AVURLAsset(url: url)
        guard (try? await asset.loadTracks(withMediaType: .audio))?.isEmpty == false else {
            throw MacTextExtractError.noAudioTrack
        }

        let audioURL = try await exportAudio(from: asset)
        debugLog("speech audio exported \(audioURL.lastPathComponent)")
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let file = try AVAudioFile(forReading: audioURL)
        let format = file.processingFormat

        // 先拿前 10 秒试两种语言，谁认出来的字多就用谁（英语片用中文模型只会出乱码）
        var chosen = first
        if candidates.count > 1 {
            var bestScore = -1
            for candidate in candidates {
                let probe = try? probeBuffer(url: audioURL, seconds: 10)
                guard let probe else { break }
                let segments = await recognizeChunk(
                    buffer: probe,
                    recognizer: candidate.recognizer,
                    onDevice: candidate.onDevice,
                    timeout: 40
                )
                let score = speechProbeScore(segments)
                debugLog("probe \(candidate.recognizer.locale.identifier) score=\(score)")
                if score > bestScore {
                    bestScore = score
                    chosen = candidate
                }
            }
        }
        let recognizer = chosen.recognizer
        let onDevice = chosen.onDevice
        debugLog("recognizer locale=\(recognizer.locale.identifier) onDevice=\(onDevice) available=\(recognizer.isAvailable)")

        let chunkSeconds = 30.0
        let chunkFrames = AVAudioFrameCount(format.sampleRate * chunkSeconds)
        let maxConcurrent = 1

        var lines: [MacExtractedLine] = []
        var offset: Double = 0
        var submitted = 0
        var completed = 0
        var results: [(offset: Double, segments: [Segment])] = []

        // V6.50：30 秒切片之间互相独立，之前串行 await 让长音频几乎按 0.8×时长走。
        // 这里最多 3 片同时在识别，读取音频仍串行，内存里最多 3 个 30 秒 PCM buffer。
        await withTaskGroup(of: (Double, [Segment]).self) { group in
            func drainOne() async {
                guard let next = await group.next() else { return }
                results.append((next.0, next.1))
                completed += 1
                onProgress(min(1, Double(completed) / Double(max(chunks, 1))))
            }

            while file.framePosition < file.length {
                if Task.isCancelled {
                    group.cancelAll()
                    return
                }
                let remaining = file.length - file.framePosition
                let frames = AVAudioFrameCount(min(Double(chunkFrames), Double(remaining)))
                guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { break }
                try? file.read(into: buffer, frameCount: frames)
                guard buffer.frameLength > 0 else { break }

                let chunkOffset = offset
                submitted += 1
                let index = submitted
                group.addTask {
                    // 每个并发切片独立一个识别器，避免同实例同时跑多个 recognitionTask
                    let local = SFSpeechRecognizer(locale: recognizer.locale) ?? recognizer
                    let segments = await recognizeChunk(
                        buffer: buffer,
                        recognizer: local,
                        onDevice: onDevice,
                        timeout: chunkSeconds * 2 + 20
                    )
                    MacTextExtractor.debugLog("chunk \(index) -> \(segments.count) segments")
                    return (chunkOffset, segments)
                }

                offset += Double(buffer.frameLength) / format.sampleRate
                if submitted >= maxConcurrent {
                    await drainOne()
                }
            }
            while completed < submitted {
                await drainOne()
            }
        }

        if Task.isCancelled { throw CancellationError() }

        for result in results.sorted(by: { $0.offset < $1.offset }) {
            for segment in result.segments where !segment.text.isEmpty {
                lines.append(MacExtractedLine(
                    start: result.offset + segment.start,
                    end: min(duration, result.offset + segment.end),
                    text: segment.text,
                    source: .speech
                ))
            }
        }
        debugLog("speech done lines=\(lines.count) chunks=\(submitted)")
        return lines
    }

    static func debugLog(_ text: String) {
        #if DEBUG
        let url = URL(fileURLWithPath: "/tmp/text_extract_debug.log")
        let line = text + "\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8)!)
            try? handle.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
        #endif
    }

    private static func exportAudio(from asset: AVURLAsset) async throws -> URL {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac-text-extract-audio-\(UUID().uuidString).m4a")
        var completed = false
        defer {
            if !completed { try? FileManager.default.removeItem(at: outputURL) }
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw MacTextExtractError.noAudioTrack
        }
        session.outputURL = outputURL
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed else {
            throw MacTextExtractError.speechUnavailable(session.error?.localizedDescription ?? T("音轨导出失败"))
        }
        completed = true
        return outputURL
    }

    private static func requestSpeechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        default:
            return false
        }
    }

    /// 语音识别候选：中文、英文各一个，在线优先（准确度高），没网络退回端上识别
    private static func speechCandidates() -> [(recognizer: SFSpeechRecognizer, onDevice: Bool)] {
        let override = UserDefaults.standard.string(forKey: "textExtractLocale")
        let identifiers = override.map { [$0] } ?? ["zh-CN", "en-US"]
        var result: [(recognizer: SFSpeechRecognizer, onDevice: Bool)] = []

        for identifier in identifiers {
            if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: identifier)),
               recognizer.isAvailable {
                result.append((recognizer, false))
            }
        }
        for identifier in identifiers where !result.contains(where: { $0.recognizer.locale.identifier == identifier }) {
            if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: identifier)),
               recognizer.supportsOnDeviceRecognition {
                result.append((recognizer, true))
            }
        }
        return result
    }

    fileprivate struct Segment {
        var start: Double
        var end: Double
        var text: String
    }

    /// V6.50：语言探测不能只比字数。中文音频用英文模型会吐出一长串拼音式乱码，
    /// 字数反而更多，原来会误选英文。这里给中文字符更高权重，中文结果优先。
    private static func speechProbeScore(_ segments: [Segment]) -> Int {
        let text = segments.map(\.text).joined()
        let cjk = text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        let latin = text.unicodeScalars.filter {
            (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value)
        }.count
        return cjk * 3 + latin
    }

    private static func mergeIntoSentences(_ segments: [Segment]) -> [Segment] {
        var merged: [Segment] = []
        for segment in segments {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if var last = merged.last, segment.start - last.end <= 0.7 {
                if needsSpace(between: last.text, and: text) {
                    last.text += " "
                }
                last.text += text
                last.end = max(last.end, segment.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(Segment(start: segment.start, end: segment.end, text: text))
            }
        }
        return merged
    }

    private static func needsSpace(between lhs: String, and rhs: String) -> Bool {
        guard let left = lhs.last, let right = rhs.first else { return false }
        return left.isASCII && right.isASCII && !left.isPunctuation && !right.isPunctuation
    }

    private static func probeBuffer(url: URL, seconds: Double) throws -> AVAudioPCMBuffer? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(min(file.length, AVAudioFramePosition(format.sampleRate * seconds)))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        try file.read(into: buffer, frameCount: frames)
        buffer.frameLength = frames
        return buffer
    }

    /// 片段全被过滤掉时，退回整段格式化文本
    private static func cachedFormatted(_ result: SFSpeechRecognitionResult) -> String? {
        let text = result.bestTranscription.formattedString
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func recognizeChunk(
        buffer: AVAudioPCMBuffer,
        recognizer: SFSpeechRecognizer,
        onDevice: Bool,
        timeout: Double
    ) async -> [Segment] {
        await withCheckedContinuation { continuation in
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = onDevice
            request.shouldReportPartialResults = false
            request.taskHint = .dictation

            let once = MacOnceGate()
            let cache = MacSpeechCache()
            let chunkDuration = Double(buffer.frameLength) / buffer.format.sampleRate
            let finish: @Sendable ([Segment]) -> Void = { segments in
                once.perform { continuation.resume(returning: segments) }
            }
            /// 端上识别经常给出空的 final（只带一个空片段），所以要把中途更完整的 partial 留底
            let resolve: @Sendable () -> [Segment] = {
                let cached = cache.best
                return cached.isEmpty ? [] : cached
            }

            let task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    MacTextExtractor.debugLog("recognition error: \(error.localizedDescription)")
                    // V6.50：识别服务报错时不会再给 final，之前会一直等到 80 秒超时，
                    // 长音频遇到一两片失败就像卡死。这里立刻交回已缓存的部分并结束这一片。
                    finish(resolve())
                    return
                }
                guard let result else { return }
                let raw = result.bestTranscription.segments.map {
                    Segment(start: $0.timestamp, end: $0.timestamp + $0.duration, text: $0.substring)
                }
                let merged = mergeIntoSentences(raw)
                if !merged.isEmpty {
                    cache.store(merged)
                }
                guard result.isFinal else { return }
                if !merged.isEmpty {
                    finish(merged)
                } else if let plain = cachedFormatted(result) {
                    finish([Segment(start: 0, end: chunkDuration, text: plain)])
                } else {
                    finish(resolve())
                }
            }

            request.append(buffer)
            request.endAudio()

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                task.cancel()
                finish(resolve())
            }
        }
    }

    /// 只放行第一次结果的闸门：识别回调与超时回调都会调用 finish。
    final class MacSpeechCache: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Segment] = []

        fileprivate var best: [Segment] {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }

        fileprivate func store(_ segments: [Segment]) {
            lock.lock()
            stored = segments
            lock.unlock()
        }
    }
}
