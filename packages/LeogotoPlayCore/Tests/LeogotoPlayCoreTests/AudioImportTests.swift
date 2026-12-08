import AVFoundation
import XCTest
@testable import LeogotoPlayCore

/// 音频（MP3 / M4A 等）只读：能入库、能拿到时长，但没有封面，也不该被当成可剪辑的视频。
final class AudioImportTests: XCTestCase {
    @MainActor
    func testAudioImportsWithoutThumbnail() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("audio-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = LibraryStore(files: VideoFileStore(root: root))
        let source = root.appendingPathComponent("note.m4a")
        try Self.writeAudio(to: source)

        let item = try await store.importVideo(
            fromTempURL: source,
            source: .files,
            suggestedTitle: "语音"
        )

        XCTAssertTrue(item.isAudio)
        XCTAssertNil(item.thumbnailName)
        XCTAssertGreaterThan(item.duration, 0.5)
        XCTAssertEqual(store.videos.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.files.videoURL(for: item.fileName).path))
    }

    func testVideoIsNotAudio() {
        XCTAssertFalse(VideoItem(title: "v", fileName: "a.MP4").isAudio)
        XCTAssertTrue(VideoItem(title: "a", fileName: "a.MP3").isAudio)
        XCTAssertTrue(VideoItem(title: "a", fileName: "a.m4a").isAudio)
    }

    /// 造一段 1 秒的 AAC 音频
    private static func writeAudio(to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)
        else { return }
        buffer.frameLength = 44_100
        try file.write(from: buffer)
    }
}
