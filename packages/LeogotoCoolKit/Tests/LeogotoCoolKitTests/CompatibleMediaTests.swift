import AVFoundation
import XCTest
@testable import LeogotoCoolKit

final class CompatibleMediaTests: XCTestCase {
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
