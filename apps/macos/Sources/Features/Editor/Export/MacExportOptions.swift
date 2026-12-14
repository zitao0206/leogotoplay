import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

// MARK: - 导出配置（V2.9.0）

/// 导出封装格式：只暴露 H.264 的 MP4 / MOV 两种，够用又不会导出失败
enum MacExportFormat: String, CaseIterable, Identifiable {
    case mp4
    case mov
    var id: String { rawValue }
    /// 容器名里不再写死编码：编码是上面单独一项，选 HEVC 时「MP4（H.264）」会自相矛盾
    var title: String { self == .mp4 ? "MP4" : "MOV" }
    var shortTitle: String { rawValue.uppercased() }
    var fileType: AVFileType { self == .mp4 ? .mp4 : .mov }
}

/// 音频导出格式：编码固定为 AAC；容器可选 M4A（MP4 封装，兼容性最好）
/// 或裸 AAC（ADTS 封装，文件后缀 .aac，很多音频工具和播放器直接认）。
/// MP3 编码器苹果不提供，这里不做。
enum MacAudioExportFormat: String, CaseIterable, Identifiable {
    case m4a
    case aac

    var id: String { rawValue }

    var title: String {
        switch self {
        case .m4a: return "M4A"
        case .aac: return "AAC"
        }
    }

    var fileExtension: String { rawValue }
    /// 裸 AAC 用 ADTS 封装：AVAssetWriter 不支持直接写，需要编码后重新封一遍
    var usesADTS: Bool { self == .aac }
}

/// 音频码率：下拉里直接写 kbps
enum MacAudioExportBitrate: Int, CaseIterable, Identifiable {
    case k128 = 128
    case k192 = 192
    case k256 = 256
    case k320 = 320

    var id: Int { rawValue }
    var title: String { "\(rawValue) kbps" }
}

/// 音频采样率
enum MacAudioExportSampleRate: Int, CaseIterable, Identifiable {
    case hz44100 = 44100
    case hz48000 = 48000

    var id: Int { rawValue }
    var title: String { "\(rawValue) Hz" }
}

/// 导出编码：H.264 通用，HEVC 同画质更省空间
enum MacExportCodec: String, CaseIterable, Identifiable {
    case h264
    case hevc

    var id: String { rawValue }

    /// 传给 Core 的编码标识（`VideoExporter.ExportPlan.codec`）
    var coreValue: String { self == .hevc ? "hevc" : "h264" }

    var title: String { self == .hevc ? "HEVC（H.265）" : "H.264" }

    /// 源片编码标识（"h264" / "hevc"）映射回选项
    init(sourceCodec: String) {
        self = sourceCodec.lowercased() == "hevc" ? .hevc : .h264
    }
}

/// 导出分辨率：macOS 端自己的档位（不动两端共用的 `VideoExporter.Quality`）。
/// 菜单里直接标出具体像素尺寸；最低档为 854×480。
enum MacExportResolution: String, CaseIterable, Identifiable {
    case original
    case p1080
    case p720
    case p480

    var id: String { rawValue }

    /// 目标短边；`nil` 表示保持源片尺寸
    var targetShortSide: Double? {
        switch self {
        case .original: return nil
        case .p1080: return 1080
        case .p720: return 720
        case .p480: return 480
        }
    }

    /// 共用设置里存的是旧的三档，打开面板时映射回来
    init(_ quality: VideoExporter.Quality) {
        switch quality {
        case .highest: self = .original
        case .p1080: self = .p1080
        case .p720: self = .p720
        }
    }
}

/// 导出帧率：跟随源片，或手工降到更低的一档（只降不升，不插帧）
enum MacExportFrameRate: Equatable {
    case followSource
    case fps(Double)

    static let choices: [Double] = [24, 25, 30, 50, 60]

    var value: Double? {
        if case let .fps(v) = self { return v }
        return nil
    }

    static func label(_ value: Double) -> String {
        value == floor(value) ? String(Int(value)) : String(format: "%.2f", value)
    }
}

/// 导出码率：推荐（按源码率折算）/ 更低 / 更高 / 自定义
enum MacExportBitrate: Equatable {
    case recommended
    case lower
    case higher
    case custom

    /// 存进 UserDefaults 用的键，不跟随语言变化
    var storageKey: String {
        switch self {
        case .recommended: return "recommended"
        case .lower: return "lower"
        case .higher: return "higher"
        case .custom: return "custom"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "recommended": self = .recommended
        case "lower": self = .lower
        case "higher": self = .higher
        case "custom": self = .custom
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .recommended: return T("推荐")
        case .lower: return T("更低")
        case .higher: return T("更高")
        case .custom: return T("自定义")
        }
    }
}

/// 导出配置的全局偏好
enum MacExportPrefs {
    /// 是否缓存上一次的导出参数；关闭后每次打开导出页都回到默认值
    static let saveSettingsKey = "leogotoplay.mac.exportSaveSettings"

    /// 未设置过时默认开启，保持原有「记住上次选择」的行为
    static var savesSettings: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: saveSettingsKey) as? Bool ?? true
    }
}

/// 一次导出的全部参数（标题、落地目录、分辨率、帧率、码率、封装格式）
struct MacExportOptions: Equatable {
    var title: String
    var directory: URL
    var quality: MacExportResolution
    var frameRate: MacExportFrameRate = .followSource
    var bitrate: MacExportBitrate = .recommended
    /// 「自定义」码率，单位 Mbps；0 表示还没填，按推荐值算
    var customMbps: Double = 0
    var format: MacExportFormat
    /// 画面编码：H.264 / HEVC
    var codec: MacExportCodec = .h264
    /// 导出页「视频导出」段落是否勾选
    var exportsVideo: Bool = true
    /// 导出页「音频导出」段落是否勾选；和视频同时勾选时会另外产出一个音频文件
    var exportsAudio: Bool = false
    var audioFormat: MacAudioExportFormat = .m4a
    var audioBitrate: MacAudioExportBitrate = .k192
    var audioSampleRate: MacAudioExportSampleRate = .hz44100

    /// 上次用过的目录记在 UserDefaults 里，下次打开还停在那儿
    static let directoryKey = "leogotoplay.mac.exportDirectory"
    /// 上次用过的分辨率 / 帧率 / 码率 / 格式：点「导出」直接开跑，不再每次都弹配置面板
    static let qualityKey = "leogotoplay.mac.exportQuality"
    static let frameRateKey = "leogotoplay.mac.exportFrameRate"
    static let bitrateKey = "leogotoplay.mac.exportBitrate"
    static let customMbpsKey = "leogotoplay.mac.exportCustomMbps"
    static let formatKey = "leogotoplay.mac.exportFormat"
    static let codecKey = "leogotoplay.mac.exportCodec"
    static let exportsVideoKey = "leogotoplay.mac.exportVideo"
    static let exportsAudioKey = "leogotoplay.mac.exportAudio"
    static let audioFormatKey = "leogotoplay.mac.exportAudioFormat"
    static let audioBitrateKey = "leogotoplay.mac.exportAudioBitrate"
    static let audioSampleRateKey = "leogotoplay.mac.exportAudioSampleRate"
    /// 目录的 security-scoped bookmark：沙盒里只存路径，重启后就没有写权限了
    static let directoryBookmarkKey = "leogotoplay.mac.exportDirectoryBookmark"

    /// 用户在面板里选过目录后调用：路径给 UI 用，书签留给下次真正写入时换授权
    static func rememberDirectory(_ url: URL) {
        guard MacExportPrefs.savesSettings else { return }
        UserDefaults.standard.set(url.path, forKey: directoryKey)
        if let scoped = try? url.bookmarkData(options: .withSecurityScope,
                                             includingResourceValuesForKeys: nil,
                                             relativeTo: nil) {
            UserDefaults.standard.set(scoped, forKey: directoryBookmarkKey)
        }
    }

    /// 取出上次的目录：优先解书签（能拿到沙盒授权），解不开再退回纯路径
    static func savedDirectory() -> URL? {
        if let data = UserDefaults.standard.data(forKey: directoryBookmarkKey) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data,
                                  options: [.withSecurityScope],
                                  relativeTo: nil,
                                  bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) {
                if stale {
                    // 目录被移动/重命名过：重新签一张，下次就不用再解旧的
                    rememberDirectory(url)
                }
                return url
            }
        }
        guard let path = UserDefaults.standard.string(forKey: directoryKey) else { return nil }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 记住这次的选择，下次打开配置页时沿用
    /// 只保存参数选择，不碰目录书签：面板里每改一项就调用，开销很小
    static func rememberChoices(_ options: MacExportOptions) {
        guard MacExportPrefs.savesSettings else { return }
        #if DEBUG
        // 隔离验证跑的是临时目录：别把 /tmp 这类测试选择写进用户真实的导出默认
        if UserDefaults.standard.string(forKey: "dataRoot") != nil { return }
        #endif
        let defaults = UserDefaults.standard
        defaults.set(options.quality.rawValue, forKey: qualityKey)
        defaults.set(options.frameRate.value ?? 0, forKey: frameRateKey)
        defaults.set(options.bitrate.storageKey, forKey: bitrateKey)
        defaults.set(options.customMbps, forKey: customMbpsKey)
        defaults.set(options.format.rawValue, forKey: formatKey)
        defaults.set(options.codec.rawValue, forKey: codecKey)
        defaults.set(options.exportsVideo, forKey: exportsVideoKey)
        defaults.set(options.exportsAudio, forKey: exportsAudioKey)
        defaults.set(options.audioFormat.rawValue, forKey: audioFormatKey)
        defaults.set(options.audioBitrate.rawValue, forKey: audioBitrateKey)
        defaults.set(options.audioSampleRate.rawValue, forKey: audioSampleRateKey)
    }

    static func remember(_ options: MacExportOptions) {
        #if DEBUG
        // 隔离验证跑的是临时目录：别把 /tmp 这类测试选择写进用户真实的导出默认
        if UserDefaults.standard.string(forKey: "dataRoot") != nil { return }
        #endif
        rememberChoices(options)
        rememberDirectory(options.directory)
    }

    /// 用户是否真的存过一组参数；没存过时仍按源片参数生成默认配置
    static var hasSavedChoices: Bool {
        UserDefaults.standard.object(forKey: qualityKey) != nil
    }

    /// 关闭「保存导出参数」时清空缓存，之后再打开也从未改动的默认值开始
    static func clearSavedSettings() {
        let defaults = UserDefaults.standard
        [qualityKey, frameRateKey, bitrateKey, customMbpsKey, formatKey, codecKey,
         exportsVideoKey, exportsAudioKey, audioFormatKey, audioBitrateKey, audioSampleRateKey,
         directoryKey, directoryBookmarkKey].forEach { defaults.removeObject(forKey: $0) }
    }

    static func defaultOptions(title: String) -> MacExportOptions {
        let defaults = UserDefaults.standard
        guard MacExportPrefs.savesSettings else {
            return MacExportOptions(
                title: title.isEmpty ? T("未命名项目") : title,
                directory: MacExportPaths.downloads,
                quality: MacExportResolution(ExportSettings.quality),
                frameRate: .followSource,
                bitrate: .recommended,
                customMbps: 0,
                format: .mp4,
                codec: .h264,
                exportsVideo: true,
                exportsAudio: false,
                audioFormat: .m4a,
                audioBitrate: .k192,
                audioSampleRate: .hz44100
            )
        }
        let dir = savedDirectory() ?? MacExportPaths.downloads
        let quality = defaults.string(forKey: qualityKey).flatMap(MacExportResolution.init(rawValue:))
            ?? MacExportResolution(ExportSettings.quality)
        let fps = defaults.double(forKey: frameRateKey)
        let bitrate = defaults.string(forKey: bitrateKey).flatMap(MacExportBitrate.init(storageKey:)) ?? .recommended
        let format = defaults.string(forKey: formatKey).flatMap(MacExportFormat.init(rawValue:)) ?? .mp4
        let codec = defaults.string(forKey: codecKey).flatMap(MacExportCodec.init(rawValue:)) ?? .h264
        let exportsAudio = defaults.object(forKey: exportsAudioKey) as? Bool ?? false
        let exportsVideo = defaults.object(forKey: exportsVideoKey) as? Bool ?? true
        let audioFormat = defaults.string(forKey: audioFormatKey).flatMap(MacAudioExportFormat.init(rawValue:)) ?? .m4a
        let audioBitrate = (defaults.object(forKey: audioBitrateKey) as? Int)
            .flatMap(MacAudioExportBitrate.init(rawValue:)) ?? .k192
        let audioSampleRate = (defaults.object(forKey: audioSampleRateKey) as? Int)
            .flatMap(MacAudioExportSampleRate.init(rawValue:)) ?? .hz44100
        return MacExportOptions(
            title: title.isEmpty ? T("未命名项目") : title,
            directory: FileManager.default.fileExists(atPath: dir.path) ? dir : MacExportPaths.downloads,
            quality: quality,
            frameRate: fps > 0 ? .fps(fps) : .followSource,
            bitrate: bitrate,
            customMbps: defaults.double(forKey: customMbpsKey),
            format: format,
            codec: codec,
            exportsVideo: exportsVideo,
            exportsAudio: exportsAudio,
            audioFormat: audioFormat,
            audioBitrate: audioBitrate,
            audioSampleRate: audioSampleRate
        )
    }

    var fileName: String {
        let cleaned = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? T("未命名项目") : cleaned
    }

    /// 音频文件的落点：视频也导时加「-音频」后缀，避免和同名视频混淆
    var audioDestinationURL: URL {
        let fm = FileManager.default
        let ext = audioFormat.fileExtension
        var candidate = directory.appendingPathComponent("\(fileName)-音频.\(ext)")
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(fileName)-音频-\(index).\(ext)")
            index += 1
        }
        return candidate
    }

    /// 重名自动加 -2、-3 …，不覆盖已有文件
    var destinationURL: URL {
        let fm = FileManager.default
        let base = fileName
        var candidate = directory.appendingPathComponent("\(base).\(format.rawValue)")
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base)-\(index).\(format.rawValue)")
            index += 1
        }
        return candidate
    }
}
