import Foundation
import SwiftUI
import LeogotoPlayCore

/// 全局可配置项：首页 Tab 结构、功能开关。
/// 想调整 Tab 数量 / 顺序 / 显隐，只改 `AppConfig.current.tabs` 即可。
struct AppConfig {

    enum Tab: String, CaseIterable, Identifiable {
        case cut
        case list
        case mine

        var id: String { rawValue }

        var title: String {
            switch self {
            case .cut: return "Cut"
            case .list: return "Library"
            case .mine: return "Me"
            }
        }

        var subtitle: String {
            switch self {
            case .cut: return L("剪辑")
            case .list: return L("视频库")
            case .mine: return "Me"
            }
        }

        var systemImage: String {
            switch self {
            case .cut: return "scissors"
            case .list: return "square.grid.2x2.fill"
            case .mine: return "person.crop.circle.fill"
            }
        }
    }

    /// 首页展示的 Tab，顺序即展示顺序。（V2.0.1：List 提到 Cut 前面）
    var tabs: [Tab] = [.list, .cut, .mine]

    /// 是否允许从系统相册导入视频进行剪辑。
    var allowsPhotoImport = true

    /// 是否允许从「文件」App 导入视频。
    var allowsFileImport = true

    /// 是否允许未登录用户使用剪辑功能。
    var allowsAnonymousEditing = true

    /// 实际展示的 Tab：按 `tabs` 顺序过滤掉用户在设置里关掉的那一个。
    /// Mine 恒定显示，List / Cut 由 `TabPrefs` 控制。
    var visibleTabs: [Tab] {
        tabs.filter { TabPrefs.isVisible($0) }
    }

    static let current = AppConfig()
}

/// V4.0：首页 Tab 显隐偏好，存本地 UserDefaults，设置页与 Tab 栏共享同一组 key。
enum TabPrefs {
    static let showListKey = "tab.list.visible"
    static let showCutKey = "tab.cut.visible"

    static func isVisible(_ tab: AppConfig.Tab) -> Bool {
        switch tab {
        case .list: return UserDefaults.standard.object(forKey: showListKey) as? Bool ?? true
        case .cut: return UserDefaults.standard.object(forKey: showCutKey) as? Bool ?? true
        case .mine: return true
        }
    }
}

/// V6.31：播放与后台偏好。播放器「其他」面板和 Me 设置共用同一组 key，
/// 两处都用 @AppStorage 绑定，改一处另一处即时同步。
/// V6.41：循环播放模式的选择也在此持久化（currentPlaybackMode / savePlaybackMode）。
enum PlaybackPrefs {
    static let backgroundPlayKey = "playback.background.enabled"
    static let pictureInPictureKey = "playback.pip.enabled"

    /// 默认导出落点，存 IOSExportDestination.rawValue（"album" / "library"），默认相册。
    static let exportDestinationKey = "export.destination.default"

    /// V6.41：循环播放模式，存 PlaybackMode.rawValue（"repeatOne" / "listLoop" /
    /// "listOnce" / "stopAtEnd"）。玩家在播放器里点选后写入，下次打开沿用。
    static let playbackModeKey = "playback.mode"

    /// V6.41：记住上一次的循环模式。装机（无缓存）或值非法时默认 `.stopAtEnd`
    /// —— 即循环菜单的第一项「单曲停止」（播放一次就停止）：
    /// `loopMenuModes = allCases.reversed()`，`.stopAtEnd` 排在弹层最上方。
    static var currentPlaybackMode: PlaybackMode {
        guard let raw = UserDefaults.standard.string(forKey: playbackModeKey),
              let mode = PlaybackMode(rawValue: raw) else { return .stopAtEnd }
        return mode
    }

    /// V6.41：用户点选循环模式后落盘，下次打开播放器沿用。
    static func savePlaybackMode(_ mode: PlaybackMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: playbackModeKey)
    }
}
