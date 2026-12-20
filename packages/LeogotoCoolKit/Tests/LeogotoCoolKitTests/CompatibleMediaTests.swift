import AVFoundation
import XCTest
@testable import LeogotoCoolKit

final class CompatibleMediaTests: XCTestCase {
    @MainActor
    func testStreamingSeeks() async throws {
        guard let path = ProcessInfo.processInfo.environment["LEOCOOL_STREAM_MP4"] else {
            throw XCTSkip("Set LEOCOOL_STREAM_MP4 to a long variable-resolution video with audio")
        }
        let source = URL(fileURLWithPath: path)
        let (asset, stream) = try await CompatibleMedia.shared.playback(source) { _ in
            XCTFail("Unexpected conversion")
        }
        let reader = try XCTUnwrap(stream)
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        let duration = try await asset.load(.duration).seconds
        for time in [0, duration * 0.726, 80, 107, duration - 2, 1] {
            let start = Date()
            let reached = await player.seek(to: CMTime(seconds: time, preferredTimescale: 600),
                                            toleranceBefore: .zero, toleranceAfter: .zero)
            XCTAssertTrue(reached)
            XCTAssertEqual(player.currentTime().seconds, time, accuracy: 0.05)
            var found = false
            for _ in 0..<200 {
                if case .image(let frame) = try await reader.pull(time) {
                    print("Seek", time, frame.width, Date().timeIntervalSince(start))
                    found = true
                    break
                }
            }
            XCTAssertTrue(found)
        }
        player.play()
        try await Task.sleep(nanoseconds: 750_000_000)
        XCTAssertGreaterThan(player.currentTime().seconds, 1.1)
        player.pause()
        // Rapid scrubs supersede unfinished pulls. Decode through a format switch.
        for target in [duration * 0.9, 4, duration * 0.7, 9] {
            _ = try await reader.pull(target)
        }
        var widths = Set<Int>()
        for index in 0..<60 {
            let target = 78.0 + Double(index) / 30
            for _ in 0..<200 {
                let result = try await reader.pull(target)
                if case .pending = result { continue }
                if case .image(let frame) = result { widths.insert(frame.width) }
                break
            }
        }
        XCTAssertGreaterThan(widths.count, 1)
    }

    @MainActor
    func testBackgroundProxy() async throws {
        guard let path = ProcessInfo.processInfo.environment["LEOCOOL_VARIABLE_MP4"] else { throw XCTSkip() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let (original, session) = try await CompatibleMedia.shared.editing(url)
        let media = try XCTUnwrap(session)
        XCTAssertEqual(original.url, url)
        XCTAssertNil(media.proxy)
        let frame = try await media.thumbnails.thumbnail(at: 2)
        XCTAssertLessThanOrEqual(frame.width, 200)
        try await media.waitForProxy(cancelled: { false }, update: { _ in })
        let proxy = try XCTUnwrap(media.proxy)
        defer { try? FileManager.default.removeItem(at: proxy.url) }
        XCTAssertNotNil(media.proxyTrack)
        let (cached, next) = try await CompatibleMedia.shared.editing(url)
        XCTAssertNil(next)
        XCTAssertEqual(cached.url, proxy.url)
    }

    @MainActor
    func testEditorPreview() async throws {
        guard let path = ProcessInfo.processInfo.environment["LEOCOOL_STREAM_MP4"] else { throw XCTSkip() }
        let url = URL(fileURLWithPath: path)
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let source = try XCTUnwrap(tracks.first)
        let size = try await source.load(.naturalSize)
        let reader = try XCTUnwrap(StreamingVideo(url, size: size, transform: .identity))
        let comp = AVMutableComposition()
        let track = try XCTUnwrap(comp.addMutableTrack(withMediaType: .video, preferredTrackID: 1))
        let range = CMTimeRange(start: CMTime(seconds: 1500, preferredTimescale: 600), duration: CMTime(value: 8, timescale: 1))
        try track.insertTimeRange(range, of: source, at: .zero)
        track.scaleTimeRange(track.timeRange, toDuration: CMTime(value: 4, timescale: 1))
        let geometry = CompositionSegment(timeRange: track.timeRange, naturalSize: size, preferredTransform: .identity)
        let preview = try XCTUnwrap(EditorPreview.make(track: track, segments: [geometry], readers: [url: reader], size: size, fps: 30))
        let item = AVPlayerItem(asset: comp)
        item.videoComposition = preview
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.play()
        var frames = 0
        for _ in 0..<200 {
            try await Task.sleep(nanoseconds: 20_000_000)
            let time = player.currentTime()
            if output.hasNewPixelBuffer(forItemTime: time),
               output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) != nil { frames += 1 }
            if frames >= 5 { break }
        }
        player.pause()
        XCTAssertGreaterThanOrEqual(frames, 5, "\(String(describing: item.error))")
        let generator = AVAssetImageGenerator(asset: comp)
        generator.videoComposition = preview
        for seconds in [2, 0, 3] {
            let result = try await generator.image(at: CMTime(value: Int64(seconds), timescale: 1))
            XCTAssertEqual(result.image.width, 1280)
        }
    }

    func testRemoteMediaBypassesLocalConversion() async throws {
        let url = URL(string: "https://example.invalid/media.mp4")!
        let result = try await CompatibleMedia.shared.resolve(url)
        XCTAssertEqual(result, url)
    }

    func testMissingSourceIsNotReplacedByCachedVideo() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        do {
            _ = try await CompatibleMedia.shared.resolve(url)
            XCTFail("Expected missing file error")
        } catch {
            XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain)
        }
    }

    // Use a local MP4 with an incompatible middle section. Never ship user media as a fixture.
    func testVariableResolutionPlaybackAndEdit() async throws {
        guard let path = ProcessInfo.processInfo.environment["LEOCOOL_VARIABLE_MP4"] else {
            throw XCTSkip("Set LEOCOOL_VARIABLE_MP4 to a variable-resolution H.264 sample")
        }
        let original = URL(fileURLWithPath: path)
        let resolver = CompatibleMedia.shared
        async let playerURL = resolver.resolve(original)
        async let editorURL = resolver.resolve(original)
        let (url, second) = try await (playerURL, editorURL)
        XCTAssertNotEqual(url, original)
        XCTAssertEqual(url, second)
        let cached = try await resolver.resolve(original)
        XCTAssertEqual(url, cached)
        let native = try await resolver.resolve(url)
        XCTAssertEqual(native, url)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let composition = AVMutableComposition()
        let range = CMTimeRange(start: CMTime(seconds: duration * 0.5, preferredTimescale: 600),
                                duration: CMTime(seconds: 2, preferredTimescale: 600))
        try await composition.insertTimeRange(range, of: asset, at: .zero)
        let audio = try await composition.loadTracks(withMediaType: .audio)
        XCTAssertFalse(audio.isEmpty)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: output) }
        let export = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality))
        export.outputURL = output
        export.outputFileType = .mp4
        await export.export()
        XCTAssertEqual(export.status, .completed, export.error?.localizedDescription ?? "")
        let frame = try await AVAssetImageGenerator(asset: AVURLAsset(url: output)).image(at: .zero)
        XCTAssertGreaterThan(frame.image.width, 0)
    }
}
