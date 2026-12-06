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

    // MARK: - V6.49 长按快进

    /// 长按画面时临时使用的播放倍速，存 Double。默认 2.0x。
    static let longPressRateKey = "playback.longPress.rate"

    /// 可选倍速，也是唯一合法集合：读出来不在集合里（旧缓存 / 被改坏）一律回落默认值。
    static let longPressRates: [Double] = [1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0]

    static let defaultLongPressRate: Double = 2.0

    /// V6.51：0 表示「关闭」，对应倍速列表最上面那一项。跟倍速存在同一个 key 里，
    /// 关闭 / 重新开启不必多一个开关，也不会丢掉用户上次选的倍速之外的任何状态。
    static let longPressDisabledValue: Double = 0

    /// 当前长按快进倍速。播放器每次长按都现读一次，所以设置页改完立刻生效。
    static var currentLongPressRate: Double {
        guard let stored = UserDefaults.standard.object(forKey: longPressRateKey) as? Double else {
            return defaultLongPressRate
        }
        if abs(stored - longPressDisabledValue) < 0.001 { return longPressDisabledValue }
        guard longPressRates.contains(where: { abs($0 - stored) < 0.001 }) else {
            return defaultLongPressRate
        }
        return stored
    }

    /// 长按快进是否启用。关闭时播放器连 0.35s 计时都不起，长按画面就只是普通按住。
    static var isLongPressFastForwardEnabled: Bool { currentLongPressRate > 0 }

    static func saveLongPressRate(_ value: Double) {
        if abs(value - longPressDisabledValue) < 0.001 {
            UserDefaults.standard.set(longPressDisabledValue, forKey: longPressRateKey)
            return
        }
        guard longPressRates.contains(where: { abs($0 - value) < 0.001 }) else { return }
        UserDefaults.standard.set(value, forKey: longPressRateKey)
    }

    /// 设置页文案：关闭档显示「关闭快进」，其余显示「2x」。
    static func longPressMenuLabel(_ value: Double) -> String {
        abs(value - longPressDisabledValue) < 0.001 ? L("关闭快进") : longPressRateLabel(value)
    }

    /// 1.5 → "1.5x"、2 → "2x"、2.5 → "2.5x"：整数不带小数点，与播放器倍速胶囊一致。
    static func longPressRateLabel(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.001 { return "\(Int(value.rounded()))x" }
        return String(format: "%.1fx", value)
    }

    // MARK: - V6.46 记住播放位置（V6.47 文件原子写 / V6.48 双写 + 缓存加固）

    /// 是否记住每个视频上次看到的位置。装机默认关闭，不改变既有行为。
    /// 该开关仍由 @AppStorage / UserDefaults 驱动；写位置时顺带 synchronize，保证它一起落盘。
    static let rememberPositionKey = "playback.rememberPosition.enabled"

    static var isRememberPositionEnabled: Bool {
        UserDefaults.standard.bool(forKey: rememberPositionKey)
    }

    /// V6.47：主存独立 JSON 文件（.atomic 原子写，杀 App 不丢）。
    /// V6.48：同时镜像一份到 UserDefaults 单 key，文件万一读失败/被系统清理时兜底；
    /// 内存缓存避免「一次读失败返回空字典 → 下次 save 把其它视频的位置覆盖掉」。
    private static let positionsBlobKey = "playback.positions.blob"
    private static let legacyPositionPrefix = "playback.position."
    private static let positionsFileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("playback-positions.json")
    }()

    private static var cachedPositions: [String: Double]?
    private static var didMigrateLegacyPositions = false

    private static func loadPositions() -> [String: Double] {
        if let cachedPositions { return cachedPositions }

        // 1) 主文件优先
        if let data = try? Data(contentsOf: positionsFileURL),
           let dict = try? JSONDecoder().decode([String: Double].self, from: data) {
            cachedPositions = dict
            return dict
        }
        // 2) UserDefaults 镜像兜底（顺手把主文件补回来）
        if let dict = UserDefaults.standard.dictionary(forKey: positionsBlobKey) as? [String: Double] {
            cachedPositions = dict
            writePositions(dict)
            return dict
        }
        // 3) 一次性迁移 V6.46 存在 UserDefaults 里的散 key，避免升级后旧进度凭空消失
        var migrated: [String: Double] = [:]
        if !didMigrateLegacyPositions {
            didMigrateLegacyPositions = true
            for (key, value) in UserDefaults.standard.dictionaryRepresentation() {
                guard key.hasPrefix(legacyPositionPrefix),
                      let seconds = value as? Double, seconds > 0 else { continue }
                migrated[String(key.dropFirst(legacyPositionPrefix.count))] = seconds
            }
            if !migrated.isEmpty { writePositions(migrated) }
        }
        cachedPositions = migrated
        return migrated
    }

    private static func writePositions(_ dict: [String: Double]) {
        cachedPositions = dict
        if let data = try? JSONEncoder().encode(dict) {
            // .atomic：先写临时文件再 rename，杀 App 时要么旧文件要么新文件，不会写坏
            try? data.write(to: positionsFileURL, options: .atomic)
        }
        // 镜像一份到 UserDefaults，主文件万一读不到还能兜底
        UserDefaults.standard.set(dict, forKey: positionsBlobKey)
        // 开关也在 UserDefaults 里，强制落盘避免杀 App 后开关自己回到 false
        _ = UserDefaults.standard.synchronize()
    }

    /// 读取上次位置（秒）。开关关闭 / 无缓存 / 值为 0 都返回 nil。
    /// V6.48：文件 → 镜像 → V6.46 散 key 三级兜底，避免任何一次升级/清理造成「全丢」。
    static func savedPosition(for itemID: UUID) -> Double? {
        guard isRememberPositionEnabled else { return nil }
        let key = itemID.uuidString
        let value = loadPositions()[key] ?? 0
        if value > 0 { return value }
        let legacy = UserDefaults.standard.double(forKey: legacyPositionPrefix + key)
        return legacy > 0 ? legacy : nil
    }

    static func savePosition(_ seconds: Double, for itemID: UUID) {
        guard isRememberPositionEnabled, seconds.isFinite, seconds > 0 else { return }
        var dict = loadPositions()
        dict[itemID.uuidString] = seconds
        writePositions(dict)
    }

    /// 播完 / 回到片头时清掉，下次从头播。
    static func clearPosition(for itemID: UUID) {
        var dict = loadPositions()
        guard dict.removeValue(forKey: itemID.uuidString) != nil else { return }
        writePositions(dict)
        UserDefaults.standard.removeObject(forKey: legacyPositionPrefix + itemID.uuidString)
    }
}
