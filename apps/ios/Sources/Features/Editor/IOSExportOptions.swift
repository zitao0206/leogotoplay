import AVFoundation
import Foundation
import LeogotoPlayCore

// MARK: - iOS 导出参数（V6.6.1）

/// 封装格式：和 Mac 端一致，只给 MP4 / MOV 两种容器
enum IOSExportFormat: String, CaseIterable, Identifiable {
    case mp4
    case mov

    var id: String { rawValue }

    /// 容器名里不再写死编码：编码是下面单独一项，选 HEVC 时「MP4（H.264）」会自相矛盾
    var title: String {
        switch self {
        case .mp4: return "MP4"
        case .mov: return "MOV"
        }
    }
    var shortTitle: String { rawValue.uppercased() }
    var fileType: AVFileType {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        }
    }
}

/// 导出编码：H.264 通用，HEVC 同画质更省空间（与 Mac 端同一套档位）
enum IOSExportCodec: String, CaseIterable, Identifiable {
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

/// 导出分辨率：iOS 端自己的档位（不动两端共用的 `VideoExporter.Quality`）。
/// 菜单里直接标出具体像素尺寸；最低档 854×480，和 Mac 端一致。
enum IOSExportResolution: String, CaseIterable, Identifiable {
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

    /// 按源片短边猜一个默认档（和 Mac 打开面板时跟随源片的口径一致）
    init(shortSide: Double) {
        if abs(shortSide - 1080) <= 60 { self = .p1080 }
        else if abs(shortSide - 720) <= 60 { self = .p720 }
        else if abs(shortSide - 480) <= 60 { self = .p480 }
        else { self = .original }
    }
}

/// 导出帧率：跟随源片，或手工降到更低的档位（只降不升，不插帧）
enum IOSExportFrameRate: Equatable {
    case followSource
    case fps(Double)

    static let choices: [Double] = [24, 25, 30, 50, 60]

    var value: Double? {
        if case let .fps(value) = self { return value }
        return nil
    }

    static func label(_ value: Double) -> String {
        value == floor(value) ? String(Int(value)) : String(format: "%.2f", value)
    }
}

/// 导出码率：推荐（按源码率折算）/ 更低 / 更高 / 自定义
enum IOSExportBitrate: Equatable {
    case recommended
    case lower
    case higher
    case custom
}

/// 音频导出格式：和 Mac 端一样先只给 M4A（AAC 封装，安卓 / 网页 / 剪辑软件都认）
enum IOSAudioExportFormat: String, CaseIterable, Identifiable {
    case m4a

    var id: String { rawValue }
    var title: String { "M4A" }
}

/// 音频码率：128 省空间，192 默认，256 / 320 给音乐
enum IOSAudioExportBitrate: Int, CaseIterable, Identifiable {
    case k128 = 128
    case k192 = 192
    case k256 = 256
    case k320 = 320

    var id: Int { rawValue }
    var title: String { "\(rawValue) kbps" }
}

/// 音频采样率：44.1k 是音乐标准，48k 常见于视频素材
enum IOSAudioExportSampleRate: Int, CaseIterable, Identifiable {
    case hz44100 = 44100
    case hz48000 = 48000

    var id: Int { rawValue }
    var title: String { "\(rawValue) Hz" }
}

/// 导出落点：系统相册，或 App 的视频库（iOS 独有，Mac 端是选目录）
enum IOSExportDestination: String, CaseIterable, Identifiable {
    case album
    case library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .album: return L("相册")
        case .library: return L("视频库")
        }
    }
}

/// 一次导出的全部参数（名称、落点、分辨率、帧率、码率、封装格式、编码）
struct IOSExportOptions: Equatable {
    var title: String
    var destination: IOSExportDestination
    /// 两个 section 的勾选状态：和 Mac 端一致，都勾时出一段视频 + 一个「-音频」m4a
    var exportsVideo: Bool = true
    var exportsAudio: Bool = false
    var resolution: IOSExportResolution
    var frameRate: IOSExportFrameRate = .followSource
    var bitrate: IOSExportBitrate = .recommended
    /// 「自定义」码率，单位 Mbps；0 表示还没填，按推荐值算
    var customMbps: Double = 0
    var format: IOSExportFormat = .mp4
    /// 画面编码：H.264 / HEVC
    var codec: IOSExportCodec = .h264
    /// 音频导出参数（只在勾了「音频导出」时生效）
    var audioFormat: IOSAudioExportFormat = .m4a
    var audioBitrate: IOSAudioExportBitrate = .k192
    var audioSampleRate: IOSAudioExportSampleRate = .hz44100

    var fileName: String {
        let cleaned = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? L("未命名项目") : cleaned
    }
}

/// 导出参数缓存：和 Mac 端一样，下次打开面板沿用上一次确认过的这一套设置。
/// 分辨率 / 帧率 / 码率这类跟着源片走的默认值只在第一次出现，之后以用户的选择为准。
enum IOSExportSettingsStore {
    private static let prefix = "leogotoplay.ios.export."
    private static var defaults: UserDefaults { .standard }

    static func apply(to options: inout IOSExportOptions) {
        let d = defaults
        if d.object(forKey: prefix + "exportsVideo") != nil {
            options.exportsVideo = d.bool(forKey: prefix + "exportsVideo")
        }
        if d.object(forKey: prefix + "exportsAudio") != nil {
            options.exportsAudio = d.bool(forKey: prefix + "exportsAudio")
        }
        if let raw = d.string(forKey: prefix + "resolution"),
           let value = IOSExportResolution(rawValue: raw) {
            options.resolution = value
        }
        if let raw = d.string(forKey: prefix + "frameRate") {
            if raw == "source" {
                options.frameRate = .followSource
            } else if raw.hasPrefix("fps:"), let value = Double(raw.dropFirst(4)) {
                options.frameRate = .fps(value)
            }
        }
        if let raw = d.string(forKey: prefix + "bitrate") {
            switch raw {
            case "recommended": options.bitrate = .recommended
            case "lower": options.bitrate = .lower
            case "higher": options.bitrate = .higher
            case "custom": options.bitrate = .custom
            default: break
            }
        }
        if d.object(forKey: prefix + "customMbps") != nil {
            options.customMbps = d.double(forKey: prefix + "customMbps")
        }
        if let raw = d.string(forKey: prefix + "format"),
           let value = IOSExportFormat(rawValue: raw) {
            options.format = value
        }
        if let raw = d.string(forKey: prefix + "codec"),
           let value = IOSExportCodec(rawValue: raw) {
            options.codec = value
        }
        if let raw = d.string(forKey: prefix + "audioBitrate"),
           let value = Int(raw).flatMap(IOSAudioExportBitrate.init(rawValue:)) {
            options.audioBitrate = value
        }
        if let raw = d.string(forKey: prefix + "audioSampleRate"),
           let value = Int(raw).flatMap(IOSAudioExportSampleRate.init(rawValue:)) {
            options.audioSampleRate = value
        }
    }

    static func save(_ options: IOSExportOptions) {
        let d = defaults
        d.set(options.exportsVideo, forKey: prefix + "exportsVideo")
        d.set(options.exportsAudio, forKey: prefix + "exportsAudio")
        d.set(options.resolution.rawValue, forKey: prefix + "resolution")
        switch options.frameRate {
        case .followSource:
            d.set("source", forKey: prefix + "frameRate")
        case .fps(let value):
            d.set("fps:\(value)", forKey: prefix + "frameRate")
        }
        switch options.bitrate {
        case .recommended: d.set("recommended", forKey: prefix + "bitrate")
        case .lower: d.set("lower", forKey: prefix + "bitrate")
        case .higher: d.set("higher", forKey: prefix + "bitrate")
        case .custom: d.set("custom", forKey: prefix + "bitrate")
        }
        d.set(options.customMbps, forKey: prefix + "customMbps")
        d.set(options.format.rawValue, forKey: prefix + "format")
        d.set(options.codec.rawValue, forKey: prefix + "codec")
        d.set(String(options.audioBitrate.rawValue), forKey: prefix + "audioBitrate")
        d.set(String(options.audioSampleRate.rawValue), forKey: prefix + "audioSampleRate")
    }
}

/// 「?」按钮对应的说明主题（分辨率 / 帧率 / 码率 / 格式 / 编码五行都有）
enum IOSExportHelpTopic: String, Identifiable, CaseIterable {
    case resolution
    case frameRate
    case bitrate
    case format
    case codec
    case audioFormat
    case audioBitrate
    case audioSampleRate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resolution: return L("分辨率")
        case .frameRate: return L("帧率")
        case .bitrate: return L("码率")
        case .format: return L("视频格式")
        case .codec: return L("编码")
        case .audioFormat: return L("音频格式")
        case .audioBitrate: return L("音频比特率")
        case .audioSampleRate: return L("音频采样率")
        }
    }

    var body: String {
        switch self {
        case .resolution:
            return L("输出画面的像素尺寸（宽×高），是清晰度的天花板。只能缩不能提：放大会靠插值补像素，画面只会更软，选比源大的档位没有意义。体积大致随像素数线性涨，1080p 的面积是 720p 的 2.25 倍。要存档或留剪辑余量选「原始」或 1080p；只发社交平台，720p 也够。")
        case .frameRate:
            return L("每秒几张画面。这里的档位只降不升：选低于源片的帧率会抽掉多余帧，成片更小更顺，但动作快时容易顿；高于源片的档位不提供，因为不插帧只是把数字标高，画面并不会更顺。「跟随源」= 按源片帧率原样输出。")
        case .bitrate:
            return L("每秒分给画面的数据量，直接决定清晰度和体积：1080p 一般 4–8 Mbps，720p 2–4 Mbps。「推荐」按源片码率和目标像素折算，且不会超过源码率；想文件更小选「更低」（×0.6），要留后期余量选「更高」（×1.6），也可以自己填 Mbps。选 HEVC 时推荐码率会按七折折算。")
        case .format:
            return L("封装容器，两者画质与体积基本一致，差别在「外壳」。MP4 通用性最好，微信、抖音、B 站、网页、Windows 播放器都直接认。MOV 在苹果生态里更顺，Final Cut / QuickTime 友好，但部分平台或网页不认。要上传或发给别人选 MP4；只留着自己继续剪，MOV 更顺手。")
        case .audioFormat:
            return L("声音文件的封装格式，这里只提供 M4A。M4A 里装 AAC，体积小、兼容性好，剪映、Final Cut、相册和网页都能直接放。")
        case .audioBitrate:
            return L("每秒分给声音的数据量，直接决定音质和体积：128 kbps 人声、口播够用；192–256 kbps 音乐更饱满，适合默认；320 kbps 接近 CD，再高也很难听出差别。体积 = 比特率 × 时长 ÷ 8，128 kbps 一小时约 55 MB。源片码率很低时，选更高档也不会凭空变清晰。")
        case .audioSampleRate:
            return L("每秒对声音采样多少次，决定能保留多高的频率。44100 Hz 是音乐、CD 和大多数平台的标准；48000 Hz 常见于视频拍摄，和视频素材同档时不用重采样。采样率只能尽量保留、不能提，源片是 44.1k 时选 48k 只是插值补点，不会多出细节。")
        case .codec:
            return L("画面用什么编码器压缩。H.264 兼容性最好，任何设备、任何平台都能播，体积相对大一些。HEVC（H.265）同画质大约只要七成码率，文件更小，iPhone / Mac / 主流平台都支持，但个别老设备、老网页播放器不认。要发给不确定的对象选 H.264；自己存着、想省空间选 HEVC。选「原始」分辨率且其它项都没改时不会重编码，编码按源片原样保留。")
        }
    }
}
