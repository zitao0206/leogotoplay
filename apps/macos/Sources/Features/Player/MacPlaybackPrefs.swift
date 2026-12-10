import Foundation
import LeogotoPlayCore

/// Library 列表展示偏好：是否在标题后显示真实扩展名（mp4 / mp3 …）。
/// 装机默认开，用户可在 Me → Library 里关掉。
enum MacLibraryDisplayPrefs {
    static let showsExtensionsKey = "library.showFileExtensions"

    static func displayName(for item: VideoItem, showsExtensions: Bool) -> String {
        showsExtensions ? item.displayNameWithExtension : item.title
    }
}

/// V6.52 macOS：记住播放位置。
///
/// 开关 key 与 iOS 的 `PlaybackPrefs.rememberPositionKey` 同名（同一套语义：装机默认关）。
/// 进度按视频 UUID 存在 UserDefaults 的一个字典里 —— 只在暂停 / 关闭窗口 / 换片 /
/// 每 5 秒打点这几处落盘，不跟随 0.2s 的进度通知写盘。
enum MacPlaybackPrefs {
    static let rememberPositionKey = "playback.rememberPosition.enabled"

    /// 与 iOS 的文件存储分开：两端 UserDefaults 域本来就不同，这里用单 key 字典足够
    private static let positionsKey = "playback.positions.mac"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: rememberPositionKey)
    }

    private static func allPositions() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: positionsKey) as? [String: Double] ?? [:]
    }

    /// 上次看到的位置（秒）。开关关闭 / 没有记录时返回 nil。
    static func savedPosition(for id: UUID) -> Double? {
        guard isEnabled else { return nil }
        let value = allPositions()[id.uuidString] ?? 0
        return value > 0 ? value : nil
    }

    static func save(_ seconds: Double, for id: UUID) {
        guard isEnabled, seconds.isFinite, seconds > 0.5 else { return }
        var dict = allPositions()
        dict[id.uuidString] = seconds
        UserDefaults.standard.set(dict, forKey: positionsKey)
    }

    /// 播完 / 回到片头时清掉，下次从头播。
    static func clear(for id: UUID) {
        var dict = allPositions()
        guard dict.removeValue(forKey: id.uuidString) != nil else { return }
        UserDefaults.standard.set(dict, forKey: positionsKey)
    }
}
