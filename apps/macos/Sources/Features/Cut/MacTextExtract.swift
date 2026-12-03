import AppKit
import AVFoundation
import LeogotoPlayCore
import Speech
import SwiftUI
import Vision

// MARK: - 数据

enum MacTextExtractPrefs {
    static let framesKey = "text.extract.frames"
    static let speechKey = "text.extract.speech"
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

    /// macOS 端比 iOS 快：画面识别按 0.04×时长，声音转写按 0.8×时长
    static func estimate(duration: Double, includeScreen: Bool, includeSpeech: Bool) -> TimeInterval {
        var seconds: TimeInterval = 1.5
        if includeScreen { seconds += duration * 0.04 }
        if includeSpeech { seconds += duration * 0.8 }
        return max(3, seconds)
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
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> MacTextExtractResult {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds

        let framesTotal = includeScreen ? max(1, Int(duration / 0.5)) : 0
        let speechChunks = includeSpeech ? max(1, Int(ceil(duration / 30.0))) : 0
        let screenWeight = includeScreen ? (includeSpeech ? 0.35 : 1.0) : 0.0
        let speechWeight = includeSpeech ? (includeScreen ? 0.65 : 1.0) : 0.0

        var lines: [MacExtractedLine] = []
        var warnings: [String] = []

        if includeScreen {
            let screen = try await screenLines(url: url, duration: duration, total: framesTotal) { value in
                onProgress(value * screenWeight, T("正在识别画面文字"))
            }
            lines.append(contentsOf: screen)
        }

        if includeSpeech {
            do {
                let speech = try await speechLines(url: url, duration: duration, chunks: speechChunks) { value in
                    onProgress(screenWeight + value * speechWeight, T("正在转写声音"))
                }
                lines.append(contentsOf: speech)
            } catch {
                // 语音失败不推翻画面文字的结果
                warnings.append(error.localizedDescription)
            }
        }

        lines.sort { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        onProgress(1.0, T("提取完成"))
        return MacTextExtractResult(lines: lines, warnings: warnings)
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
        let step = 0.5
        var nextSampleTime = 0.0
        var processed = 0
        var lines: [MacExtractedLine] = []

        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw MacTextExtractError.noVideoTrack
            }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard time + 0.001 >= nextSampleTime else { continue }
            nextSampleTime = time + step

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let text = autoreleasepool { recognize(in: pixelBuffer, orientation: orientation) }
            processed += 1
            onProgress(Double(processed) / Double(max(total, 1)))

            guard !text.isEmpty else { continue }
            if var last = lines.last, nearlySame(last.text, text) {
                // 同一句字幕连续出现（OCR 会抖一两个字）：留更完整的那句，只延长结束时间
                if normalize(text).count > normalize(last.text).count { last.text = text }
                last.end = min(duration, time + step)
                lines[lines.count - 1] = last
            } else {
                lines.append(MacExtractedLine(start: time, end: min(duration, time + step), text: text, source: .screen))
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
                let score = segments.reduce(0) { $0 + $1.text.count }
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

        var lines: [MacExtractedLine] = []
        var offset: Double = 0
        var index = 0

        while file.framePosition < file.length {
            if Task.isCancelled { throw CancellationError() }
            let remaining = file.length - file.framePosition
            let frames = AVAudioFrameCount(min(Double(chunkFrames), Double(remaining)))
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { break }
            try file.read(into: buffer, frameCount: frames)
            guard buffer.frameLength > 0 else { break }

            let segments = await recognizeChunk(
                buffer: buffer,
                recognizer: recognizer,
                onDevice: onDevice,
                timeout: chunkSeconds * 2 + 20
            )
            for segment in segments where !segment.text.isEmpty {
                lines.append(MacExtractedLine(
                    start: offset + segment.start,
                    end: min(duration, offset + segment.end),
                    text: segment.text,
                    source: .speech
                ))
            }

            offset += Double(buffer.frameLength) / format.sampleRate
            index += 1
            debugLog("chunk \(index) -> \(segments.count) segments")
            onProgress(min(1, Double(index) / Double(max(chunks, 1))))
        }
        debugLog("speech done lines=\(lines.count)")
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
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw MacTextExtractError.noAudioTrack
        }
        session.outputURL = outputURL
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed else {
            throw MacTextExtractError.speechUnavailable(session.error?.localizedDescription ?? T("音轨导出失败"))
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

private final class MacOnceGate: @unchecked Sendable {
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

// MARK: - 独立窗口

@MainActor
final class MacTextExtractWindowManager: NSObject, NSWindowDelegate {
    static let shared = MacTextExtractWindowManager()

    private var window: NSWindow?

    func open() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.title = T("一键提取文字")
        window.subtitle = "LeoCool"
        window.minSize = NSSize(width: 820, height: 620)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        window.center()
        window.delegate = self

        let testPath = UserDefaults.standard.string(forKey: "textExtractTestURL")
        let root = MacTextExtractView(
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
