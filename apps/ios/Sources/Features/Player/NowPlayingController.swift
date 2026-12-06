import AVFoundation
import MediaPlayer
import UIKit
import LeogotoPlayCore

/// V6.33：锁屏 / 控制中心 / 耳机的播放信息与远程控制。
/// - 把当前片名、时长、进度、倍速、封面写进 MPNowPlayingInfoCenter，锁屏可见。
/// - 注册 MPRemoteCommandCenter 的播放/暂停/上一段/下一段/拖动进度，
///   通过闭包回调给 PlayerViewModel（远程命令在后台线程到达，统一切回主线程）。
/// 实例由 PlayerViewModel 持有，deinit 时移除所有 command target，避免旧 VM 被闭包捕获。
@MainActor
final class NowPlayingController {
    /// 远程命令回调（都回主线程）
    var onTogglePlay: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onSeek: ((Double) -> Void)?

    private var commands: [MPRemoteCommand] = []

    /// 注册远程控制命令
    func install() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onTogglePlay?() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onTogglePlay?() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onTogglePlay?() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onNext?() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onPrevious?() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.onSeek?(position.positionTime) }
            return .success
        }
        commands = [
            center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
            center.nextTrackCommand, center.previousTrackCommand, center.changePlaybackPositionCommand
        ]
        // 系统默认会接管这些键，明确启用以获得锁屏 / 耳机线控事件
        commands.forEach { $0.isEnabled = true }
    }

    /// 更新锁屏信息
    func update(title: String, duration: Double, elapsed: Double, rate: Float, isPlaying: Bool, coverName: String?) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyMediaType: MPMediaType.movie.rawValue,
            MPMediaItemPropertyPlaybackDuration: max(duration, 0),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(elapsed, 0),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0
        ]
        if let coverName,
           let image = UIImage(contentsOfFile: VideoFileStore.shared.thumbnailURL(named: coverName).path) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// 退出播放页时清空，避免锁屏残留上一次的信息。
    /// MPNowPlayingInfoCenter / MPRemoteCommand 是线程安全的 ObjC API，可在非隔离上下文调用。
    nonisolated func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = false
        center.pauseCommand.isEnabled = false
        center.togglePlayPauseCommand.isEnabled = false
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false
    }

    nonisolated deinit {
        clear()
    }
}
