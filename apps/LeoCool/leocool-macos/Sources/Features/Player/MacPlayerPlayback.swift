import AVFoundation
import AppKit
import SwiftUI
import LeogotoCoolKit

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
            guard seconds.isFinite, scrubPreview == nil else { return }
            progress = seconds
            if let assetDuration = player.currentItem?.duration.seconds, assetDuration.isFinite, assetDuration > 0 {
                duration = assetDuration
            }
            // 每 5 秒打一次点：防止直接退出 App（不走 stop()）时丢掉最后一段进度
            let whole = Int(seconds)
            if whole % 5 == 0, whole != lastSavedSecond {
                lastSavedSecond = whole
                savePosition()
            }
        }

        player.volume = Float(volume)
        preparePlayback()
    }

    // MARK: - V6.52 记住播放位置

    /// 落盘当前进度。接近片尾视为看完，清掉记录下次从头播。
    func savePosition() {
        guard MacPlaybackPrefs.isEnabled, progress.isFinite, progress > 0.5 else { return }
        if duration > 1, progress >= duration - 0.5 {
            MacPlaybackPrefs.clear(for: current.id)
            return
        }
        MacPlaybackPrefs.save(progress, for: current.id)
    }

    /// 有记录就等 `AVPlayerItem.status == .readyToPlay` 再 seek，再起播；
    /// 没有记录直接起播。换片时 token 变，旧 item 的迟到回调自然作废。
    func armResume(autoplay: Bool) {
        resumeToken += 1
        let token = resumeToken
        resumeObserver?.invalidate()
        resumeObserver = nil

        guard let point = pendingResume else {
            if autoplay { play() }
            return
        }
        pendingResume = nil
        guard let item = player.currentItem else {
            if autoplay { play() }
            return
        }
        resumeObserver = item.observe(\.status, options: [.initial, .new]) { observed, _ in
            guard observed.status == .readyToPlay || observed.status == .failed else { return }
            DispatchQueue.main.async {
                applyResume(point, autoplay: autoplay, token: token)
            }
        }
    }

    func applyResume(_ seconds: Double, autoplay: Bool, token: Int) {
        guard token == resumeToken else { return }
        resumeObserver?.invalidate()
        resumeObserver = nil

        // 用 item 真实时长校正：resume 点不能落在片尾之外（差 1 秒起播会立刻触发播完）
        let real = player.currentItem?.duration.seconds ?? 0
        var target = seconds
        if real.isFinite, real > 1 {
            duration = real
            target = min(seconds, max(0, real - 1))
        }
        guard target > 0.5 else {
            if autoplay { play() }
            return
        }
        progress = target
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { _ in
            DispatchQueue.main.async {
                guard token == resumeToken else { return }
                if autoplay { play() }
            }
        }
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
            // 播完了，这条记录作废，下次从头播
            MacPlaybackPrefs.clear(for: current.id)
            progress = duration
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

    func preparePlayback() {
        preparation?.cancel()
        resumeToken += 1
        scrubPreview = nil
        streaming = nil
        mediaPreparation = nil
        preparingMedia = true
        preparationError = nil
        let source = playbackURL ?? current.fileURL
        preparation = Task { @MainActor in
            do {
                let (asset, decoder) = try await CompatibleMedia.shared.playback(source) { progress in
                    if !Task.isCancelled { mediaPreparation = progress }
                }
                try Task.checkCancellation()
                streaming = decoder
                player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
                preparingMedia = false
                observeEnd()
                if let decoder { videoSize = decoder.size } else { loadVideoSize() }
                armResume(autoplay: true)
            } catch {
                guard !Task.isCancelled else { return }
                preparingMedia = false
                preparationError = error.localizedDescription
            }
        }
    }

    func stop() {
        preparation?.cancel()
        savePosition()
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

    /// 单播放窗口的换片入口：session 有更新时只换 item，不重建窗口。
    func applySessionRequest(_ request: MacPlayerSession.Request) {
        guard request.id != appliedRequestID else { return }
        appliedRequestID = request.id
        load(request.item, playbackURL: request.playbackURL)
    }

    /// 视图刚出现时补一次：极快地连续打开两个视频，通知可能在订阅前就发出去了。
    func applySessionRequestIfNeeded() {
        applySessionRequest(session.request)
    }

    func load(_ video: VideoItem, playbackURL: URL? = nil) {
        savePosition()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        self.playbackURL = playbackURL
        current = video
        duration = video.duration
        progress = 0
        lastSavedSecond = -1
        pendingResume = playbackURL == nil
            ? MacPlaybackPrefs.savedPosition(for: video.id) : nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        preparePlayback()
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
        savePosition()
    }

    func seek(to seconds: Double) {
        let clamped = min(max(0, seconds), max(duration, 0.01))
        progress = clamped
        let time = CMTime(seconds: clamped, preferredTimescale: 600)
        if streaming != nil {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            player.seek(to: time)
        }
    }

    /// 方向键快退 / 快进：每次 5 秒，片头片尾自动夹住。
    func seek(by delta: Double) {
        let total = duration > 0
            ? duration
            : (player.currentItem?.duration.seconds ?? 0)
        guard total.isFinite, total > 0 else { return }
        let target = min(max(0, progress + delta), max(0, total - 0.05))
        seek(to: target)
        toast = delta > 0 ? T("快进 5 秒") : T("后退 5 秒")
        dismissToast()
    }

    /// 方向键调音量：每次 10%，范围 0–100%。
    func adjustVolume(by delta: Double) {
        volume = min(1, max(0, volume + delta))
        toast = T("音量 {1}%", Int((volume * 100).rounded()))
        dismissToast()
    }
}
