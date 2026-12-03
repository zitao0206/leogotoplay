import AVFoundation
import AppKit
import SwiftUI
import LeogotoPlayCore

extension MacPlayerView {
    // MARK: - 播放控制

    /// 00:00:00 这种「时:分:秒」，和参考稿一致
    static func hms(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.rounded()))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    func start() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
            queue: .main
        ) { time in
            let seconds = time.seconds
            guard seconds.isFinite else { return }
            progress = seconds
            if let assetDuration = player.currentItem?.duration.seconds, assetDuration.isFinite, assetDuration > 0 {
                duration = assetDuration
            }
        }

        player.volume = Float(volume)
        observeEnd()
        loadVideoSize()
        play()
    }

    func loadVideoSize() {
        guard let asset = player.currentItem?.asset else { return }
        Task {
            guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return }
            let natural = (try? await track.load(.naturalSize)) ?? CGSize(width: 16, height: 9)
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let applied = natural.applying(transform)
            let size = CGSize(width: abs(applied.width), height: abs(applied.height))
            await MainActor.run {
                if size.width > 0 && size.height > 0 {
                    videoSize = size
                    rotation = 0
                    flipH = false
                    flipV = false
                }
            }
        }
    }

    func observeEnd() {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { _ in
            if autoLoop {
                player.seek(to: .zero)
                player.rate = Float(rate)
                isPlaying = true
            } else if let next = adjacentVideo(offset: 1) {
                // 顺序播放：播完自动接当前文件夹里的下一条
                load(next)
            } else {
                isPlaying = false
            }
        }
    }

    func stop() {
        player.pause()
        setCursorHidden(false)
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    func adjacentVideo(offset: Int) -> VideoItem? {
        let items = playlistItems
        guard !items.isEmpty,
              let index = items.firstIndex(where: { $0.id == current.id }) else { return nil }
        let target = index + offset
        guard items.indices.contains(target) else { return nil }
        return items[target]
    }

    func load(_ video: VideoItem) {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        current = video
        duration = video.duration
        progress = 0
        player.pause()
        player.replaceCurrentItem(with: AVPlayerItem(url: video.fileURL))
        observeEnd()
        loadVideoSize()
        play()
    }

    func step(by offset: Int) {
        let items = playlistItems
        guard !items.isEmpty,
              let index = items.firstIndex(where: { $0.id == current.id }) else { return }
        let next = (index + offset + items.count) % items.count
        load(items[next])
    }

    func play() {
        if progress >= duration - 0.05 {
            player.seek(to: .zero)
        }
        player.rate = Float(rate)
        player.play()
        player.rate = Float(rate)
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        let clamped = min(max(0, seconds), max(duration, 0.01))
        progress = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
    }
}
