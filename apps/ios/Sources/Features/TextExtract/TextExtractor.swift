import AVFoundation
import LeogotoPlayCore
@preconcurrency import Speech
import Vision

/// V3.5：一键提取文字。两条来源：
/// 1. 画面：按 0.5s 抽帧走 Vision 文字识别，连续相同的字幕合并成一条；
/// 2. 声音：导出音轨后按 30s 切片喂端上语音识别，按片段时间码还原到全片。
enum TextExtractPrefs {
    static let framesKey = "text.extract.frames"
    static let speechKey = "text.extract.speech"
    /// 声音转写用哪种语言识别：auto / zh / en
    static let speechLocaleKey = "text.extract.locale"
    /// 结果是否去掉重复文字（相同内容只留第一次出现）
    static let dedupeKey = "text.extract.dedupe"
}

/// 识别语言只按用户选择（或系统语言）定，不再按「哪台引擎能跑」去挑：
/// 中文片子套英文识别器会得到一整篇语法通顺但完全不对的英文，比报错更坑。
enum SpeechLanguageOption: String, CaseIterable {
    case auto
    case zh
    case en

    var localeIdentifier: String {
        switch self {
        case .zh: return "zh-CN"
        case .en: return "en-US"
        case .auto:
            let tag = Locale.preferredLanguages.first ?? "en"
            return tag.hasPrefix("zh") ? "zh-CN" : "en-US"
        }
    }

    var displayName: String {
        localeIdentifier.hasPrefix("zh") ? L("中文") : "English"
    }
}

struct ExtractedLine: Identifiable {
    enum Source {
        case screen
        case speech

        var title: String {
            switch self {
            case .screen: return L("画面文字")
            case .speech: return L("语音转写")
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

struct TextExtractResult {
    var lines: [ExtractedLine]
    var warnings: [String]

    /// 复制到剪贴板用：只留文字，不带时间码
    var plainText: String {
        lines.map(\.text).joined(separator: "\n")
    }

    var screenCount: Int { lines.filter { $0.source == .screen }.count }
    var speechCount: Int { lines.filter { $0.source == .speech }.count }
}

enum TextExtractError: LocalizedError {
    case noVideoTrack
    case noAudioTrack
    case speechUnavailable(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return L("这个视频没有可识别的画面轨道")
        case .noAudioTrack: return L("这个视频没有音轨，无法做声音转文字")
        case .speechUnavailable(let reason): return L("语音识别不可用：{1}", reason)
        case .cancelled: return L("已停止提取")
        }
    }
}

enum TextExtractor {

    // MARK: - 估时

    /// 粗估耗时（真机量级：画面识别约 0.06×时长；端上转写约 1.1×时长）
    static func estimate(duration: Double, includeScreen: Bool, includeSpeech: Bool) -> TimeInterval {
        var seconds: TimeInterval = 1.5
        if includeScreen { seconds += duration * 0.06 }
        if includeSpeech {
            // 端上识别还要算上音轨导出，按 1.2× 时长给
            seconds += duration * 1.2
        }
        return max(3, seconds)
    }

    static func estimateLabel(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return L("约 {1} 秒", total) }
        let m = total / 60
        let r = total % 60
        return r == 0 ? L("约 {1} 分钟", m) : L("约 {1} 分 {2} 秒", m, r)
    }

    // MARK: - 主流程

    /// - Parameters:
    ///   - onProgress: 进度 0...1 + 当前步骤文案，从后台线程回调
    static func run(
        url: URL,
        includeScreen: Bool,
        includeSpeech: Bool,
        speechLanguage: SpeechLanguageOption = .auto,
        dedupeText: Bool = false,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> TextExtractResult {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds

        let framesTotal = includeScreen ? max(1, Int(duration / 0.5)) : 0
        let speechChunks = includeSpeech ? max(1, Int(ceil(duration / 30.0))) : 0
        let screenWeight = includeScreen ? (includeSpeech ? 0.35 : 1.0) : 0.0
        let speechWeight = includeSpeech ? (includeScreen ? 0.65 : 1.0) : 0.0

        var lines: [ExtractedLine] = []
        var warnings: [String] = []

        if includeScreen {
            let screen = try await screenLines(url: url, duration: duration, total: framesTotal) { value in
                onProgress(value * screenWeight, L("正在识别画面文字"))
            }
            lines.append(contentsOf: screen)
        }

        if includeSpeech {
            do {
                let speech = try await speechLines(
                    url: url,
                    duration: duration,
                    chunks: speechChunks,
                    language: speechLanguage
                ) { value in
                    onProgress(screenWeight + value * speechWeight, L("正在转写声音"))
                }
                lines.append(contentsOf: speech)
            } catch {
                // 语音失败不影响画面文字的结果，最后在结果里说明
                warnings.append(error.localizedDescription)
            }
        }

        lines.sort { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        if dedupeText {
            lines = deduped(lines)
        }
        onProgress(1.0, L("提取完成"))
        return TextExtractResult(lines: lines, warnings: warnings)
    }

    /// 去掉重复文字：按「去掉空白与标点、转小写」比较，相同内容只保留第一次出现的那条，
    /// 位置和时间码都沿用第一次，避免同一句字幕/同一段话反复出现。
    private static func deduped(_ lines: [ExtractedLine]) -> [ExtractedLine] {
        var seen = Set<String>()
        var result: [ExtractedLine] = []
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

    // MARK: - 画面文字

    private static func screenLines(
        url: URL,
        duration: Double,
        total: Int,
        onProgress: @escaping (Double) -> Void
    ) async throws -> [ExtractedLine] {
        let asset = AVURLAsset(url: url)
        guard let track = (try? await asset.loadTracks(withMediaType: .video))?.first else {
            throw TextExtractError.noVideoTrack
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
        )
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? TextExtractError.noVideoTrack
        }

        let orientation = videoOrientation(for: (try? await track.load(.preferredTransform)) ?? .identity)
        let step = 0.5
        var nextSampleTime = 0.0
        var processed = 0
        var lines: [ExtractedLine] = []

        while let sample = output.copyNextSampleBuffer() {
            // 取消要立刻生效：否则用户点了「停止提取」，后台还会把整段视频 OCR 完，
            // 并把过期的进度写回界面，看起来像进度倒退。
            if Task.isCancelled { throw TextExtractError.cancelled }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard time + 0.001 >= nextSampleTime else { continue }
            nextSampleTime = time + step

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let text = recognize(in: pixelBuffer, orientation: orientation)
            processed += 1
            onProgress(Double(processed) / Double(max(total, 1)))

            guard !text.isEmpty else { continue }
            if var last = lines.last, normalize(last.text) == normalize(text) {
                // 同一句字幕连续出现：延长它的结束时间，不重复输出
                last.end = min(duration, time + step)
                lines[lines.count - 1] = last
            } else {
                lines.append(ExtractedLine(start: time, end: min(duration, time + step), text: text, source: .screen))
            }
        }

        if reader.status == .failed, let error = reader.error {
            throw error
        }
        return lines
    }

    private static func recognize(in pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }

        let observations = (request.results ?? []).sorted { lhs, rhs in
            // 从上到下拼行
            lhs.boundingBox.midY > rhs.boundingBox.midY
        }
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 视频轨道带旋转时，识别要把画面转正，否则竖屏视频会整段漏字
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

    private static func normalize(_ text: String) -> String {
        text
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{3000}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    // MARK: - 声音转文字

    private static func speechLines(
        url: URL,
        duration: Double,
        chunks: Int,
        language: SpeechLanguageOption,
        onProgress: @escaping (Double) -> Void
    ) async throws -> [ExtractedLine] {
        guard await requestSpeechPermission() else {
            throw TextExtractError.speechUnavailable(L("没有语音识别权限"))
        }
        let asset = AVURLAsset(url: url)
        guard (try? await asset.loadTracks(withMediaType: .audio))?.isEmpty == false else {
            throw TextExtractError.noAudioTrack
        }
        let audioURL = try await exportAudio(from: asset)
        defer { try? FileManager.default.removeItem(at: audioURL) }

        // 语言跟随系统时，系统是中文而片子里讲英文的话，中文模型只会出一堆同音乱字。
        // 先用前 12 秒让中文/英文各认一遍，按认出来的文字是否对得上文字系统来定。
        let resolved: SpeechLanguageOption
        if language == .auto {
            resolved = await detectLanguage(audioURL: audioURL) ?? .auto
        } else {
            resolved = language
        }
        let candidates = recognizerCandidates(for: resolved.localeIdentifier)
        guard !candidates.isEmpty else {
            throw TextExtractError.speechUnavailable(
                L("当前设备没有可用的语音识别语种：{1}", resolved.displayName)
            )
        }

        let file = try AVAudioFile(forReading: audioURL)
        let format = file.processingFormat
        // 每次最多读 36s，再往回收到 24–36s 之间最安静的位置切，
        // 避免硬切在词中间：英文一个词被切断，识别会直接错一个词。
        let maxChunkSeconds = 36.0
        let minChunkSeconds = 24.0

        var lines: [ExtractedLine] = []
        var offset: Double = 0
        var index = 0
        var firstError: String?
        var candidateIndex = 0

        while file.framePosition < file.length {
            if Task.isCancelled { throw TextExtractError.cancelled }
            let startFrame = file.framePosition
            let remaining = file.length - startFrame
            let readFrames = AVAudioFrameCount(min(format.sampleRate * maxChunkSeconds, Double(remaining)))
            guard readFrames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: readFrames) else { break }
            try file.read(into: buffer, frameCount: readFrames)
            guard buffer.frameLength > 0 else { break }

            let cut = quietCutIndex(in: buffer, minSeconds: minChunkSeconds)
            buffer.frameLength = cut
            file.framePosition = startFrame + Int64(cut)

            // 在线识别（Apple 服务器模型）优先，端上模型兜底：
            // 端上 en-US 是压缩过的听写模型，英文长句明显更差。
            var outcome = ChunkOutcome(segments: [], error: nil)
            var cursor = candidateIndex
            while cursor < candidates.count {
                let candidate = candidates[cursor]
                outcome = await recognizeChunk(
                    buffer: buffer,
                    recognizer: candidate.recognizer,
                    onDevice: candidate.onDevice,
                    timeout: maxChunkSeconds * 2 + 20
                )
                if !outcome.segments.isEmpty { break }
                // 没出结果又报错（没网 / 服务器不可达）就换下一个候选；静音片不换
                if outcome.error == nil { break }
                cursor += 1
            }
            if cursor != candidateIndex, cursor < candidates.count {
                candidateIndex = cursor
            }
            if outcome.segments.isEmpty, firstError == nil, let error = outcome.error {
                firstError = error
            }
            for segment in outcome.segments where !segment.text.isEmpty {
                lines.append(ExtractedLine(
                    start: offset + segment.start,
                    end: min(duration, offset + segment.end),
                    text: segment.text,
                    source: .speech
                ))
            }

            offset += Double(buffer.frameLength) / format.sampleRate
            index += 1
            onProgress(min(1, Double(index) / Double(max(chunks, 1))))
        }

        // 一句都没识别出来时要说清原因，别只给一个空白结果
        if lines.isEmpty, let firstError {
            throw TextExtractError.speechUnavailable(firstError)
        }
        return lines
    }

    private static func exportAudio(from asset: AVURLAsset) async throws -> URL {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("text-extract-audio-\(UUID().uuidString).m4a")
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw TextExtractError.noAudioTrack
        }
        session.outputURL = outputURL
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed else {
            throw TextExtractError.speechUnavailable(session.error?.localizedDescription ?? L("音轨导出失败"))
        }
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

    /// 识别器候选：在线优先、端上兜底，且只用指定语言，绝不换一门语言顶上。
    /// 端上 en-US 是压缩听写模型，英文连贯语速下错词明显多于服务器模型。
    private static func recognizerCandidates(for identifier: String)
        -> [(recognizer: SFSpeechRecognizer, onDevice: Bool)] {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: identifier)) else { return [] }
        var result: [(recognizer: SFSpeechRecognizer, onDevice: Bool)] = []
        if recognizer.isAvailable {
            result.append((recognizer, false))
        }
        if recognizer.supportsOnDeviceRecognition {
            result.append((recognizer, true))
        }
        return result
    }

    /// 语言探测：前 12 秒分别用中文、英文各认一遍，认出来的字是否属于该语言的文字系统
    /// 决定胜负。片子讲英文而设备是中文时，中文模型会出现大量同音乱字，得分自然低。
    private static func detectLanguage(audioURL: URL) async -> SpeechLanguageOption? {
        guard let probe = try? probeBuffer(url: audioURL, seconds: 12) else { return nil }
        var best: SpeechLanguageOption?
        var bestScore = -Double.greatestFiniteMagnitude
        var bestUnits = 0.0
        for option in [SpeechLanguageOption.zh, .en] {
            guard let candidate = recognizerCandidates(for: option.localeIdentifier).first else { continue }
            let outcome = await recognizeChunk(
                buffer: probe,
                recognizer: candidate.recognizer,
                onDevice: candidate.onDevice,
                timeout: 40
            )
            let text = outcome.segments.map(\.text).joined(separator: " ")
            let score = scriptScore(text, expecting: option)
            let units = scriptUnits(text)
            // 分数接近时（英文语音被中文模型认出几个同音字）比谁认出来的内容更多
            if score > bestScore + 1 || (score > bestScore - 1 && units > bestUnits) {
                bestScore = max(bestScore, score)
                bestUnits = units
                best = option
            }
        }
        return bestScore > 0 ? best : nil
    }

    /// 中文按汉字计、英文按词计，用于判断「谁认出来的东西更多」。
    private static func scriptUnits(_ text: String) -> Double {
        var han = 0.0
        var latin = 0.0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF: han += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        return han + latin / 4.5
    }

    /// 中文候选：汉字正分、拉丁字母大幅负分；英文候选反过来。
    private static func scriptScore(_ text: String, expecting option: SpeechLanguageOption) -> Double {
        var han = 0.0
        var latin = 0.0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF: han += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        // 英文一个词大约 4–5 个字母，按词数折算，避免字母数天然多于汉字数
        let words = latin / 4.5
        return option == .zh ? han - words * 1.6 : words - han * 1.6
    }

    private static func probeBuffer(url: URL, seconds: Double) throws -> AVAudioPCMBuffer? {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(min(file.length, AVAudioFramePosition(format.sampleRate * seconds)))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        try file.read(into: buffer, frameCount: frames)
        return buffer
    }

    /// 在 minSeconds 之后找能量最低的位置切分：优先落在停顿里，不让单词被切两半。
    private static func quietCutIndex(in buffer: AVAudioPCMBuffer, minSeconds: Double) -> AVAudioFrameCount {
        let total = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        let lower = min(total, Int(rate * minSeconds))
        guard let channel = buffer.floatChannelData?[0], lower < total - 512 else {
            return AVAudioFrameCount(total)
        }

        let window = 512
        var bestStart = total - window
        var bestEnergy = Float.greatestFiniteMagnitude
        var position = lower
        while position + window <= total {
            var energy: Float = 0
            for i in position..<(position + window) {
                let value = channel[i]
                energy += value * value
            }
            if energy < bestEnergy {
                bestEnergy = energy
                bestStart = position + window / 2
            }
            position += window / 2
        }
        return AVAudioFrameCount(bestStart)
    }

    fileprivate struct Segment {
        var start: Double
        var end: Double
        var text: String
    }

    /// 识别结果是词级片段，按停顿（>0.7s）合并成句子，中文不留空格、英文补空格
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

    private struct ChunkOutcome {
        var segments: [Segment]
        var error: String?
    }

    private static func recognizeChunk(
        buffer: AVAudioPCMBuffer,
        recognizer: SFSpeechRecognizer,
        onDevice: Bool,
        timeout: Double
    ) async -> ChunkOutcome {
        await withCheckedContinuation { continuation in
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = onDevice
            request.shouldReportPartialResults = false
            request.taskHint = .dictation
            // 英文没有标点就是一整行单词，读起来没法用；端上模型也支持
            request.addsPunctuation = true

            let once = OnceGate()
            let cache = SpeechSegmentCache()
            let chunkDuration = Double(buffer.frameLength) / max(buffer.format.sampleRate, 1)
            let finish: @Sendable ([Segment], String?) -> Void = { segments, error in
                once.perform { continuation.resume(returning: ChunkOutcome(segments: segments, error: error)) }
            }

            let task = recognizer.recognitionTask(with: request) { result, error in
                guard let result else {
                    // 识别直接报错（没授权 / 引擎不可用 / 服务器不可达）时不能干等超时，
                    // 否则整段识别要白等到 timeout 才结束。把原因带回去，别静默吞掉。
                    if let error { finish([], error.localizedDescription) }
                    return
                }
                let raw = result.bestTranscription.segments.map {
                    Segment(start: $0.timestamp, end: $0.timestamp + $0.duration, text: $0.substring)
                }
                let merged = mergeIntoSentences(raw)
                if !merged.isEmpty { cache.store(merged) }
                guard result.isFinal else { return }

                if !merged.isEmpty {
                    finish(merged, nil)
                } else if !result.bestTranscription.formattedString
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    // 分段数组被过滤空但整段文本还在（英文缩写、数字常见）
                    let plain = result.bestTranscription.formattedString
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    finish([Segment(start: 0, end: chunkDuration, text: plain)], nil)
                } else {
                    finish(cache.best, nil)
                }
            }

            request.append(buffer)
            request.endAudio()

            // 超时兜底：task 不能直接进 @Sendable 闭包（SFSpeechRecognitionTask 不是 Sendable），
            // 用一个带锁的小盒子转一道，只暴露 cancel()。
            let timeoutCancel = TaskCanceller(task)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                timeoutCancel.cancel()
                finish([], L("语音识别超时"))
            }
        }
    }
}

/// 把非 Sendable 的 SFSpeechRecognitionTask 包一层，只在后台队列里取消。
private final class TaskCanceller: @unchecked Sendable {
    private let lock = NSLock()
    private var task: SFSpeechRecognitionTask?

    init(_ task: SFSpeechRecognitionTask) {
        self.task = task
    }

    func cancel() {
        lock.lock()
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
    }
}

/// 只放行第一次结果的闸门：语音识别回调与超时回调都会调用 finish。
private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func perform(_ body: () -> Void) {
        lock.lock()
        if done {
            lock.unlock()
            return
        }
        done = true
        lock.unlock()
        body()
    }
}

/// 端上识别偶尔给出空 final，只留一个 mid-utterance 的 partial；
/// 存下最完整的一次，final 为空时拿它兜底。
private final class SpeechSegmentCache: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [TextExtractor.Segment] = []

    var best: [TextExtractor.Segment] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func store(_ segments: [TextExtractor.Segment]) {
        lock.lock()
        stored = segments
        lock.unlock()
    }
}
