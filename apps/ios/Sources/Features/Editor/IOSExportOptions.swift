import AVFoundation
import Foundation
import LeogotoPlayCore

// MARK: - iOS 导出参数（V6.6.1）

/// 封装格式：和 Mac 端一致，只给 H.264 的 MP4 / MOV
enum IOSExportFormat: String, CaseIterable, Identifiable {
    case mp4
    case mov

    var id: String { rawValue }

    /// 格式名本身是通用叫法，不翻译
    var title: String { self == .mp4 ? "MP4（H.264）" : "MOV（H.264）" }
    var shortTitle: String { rawValue.uppercased() }
    var fileType: AVFileType { self == .mp4 ? .mp4 : .mov }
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

/// 导出落点：系统相册，或 App 的视频库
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

/// 一次导出的全部参数（名称、落点、分辨率、帧率、码率、封装格式）
struct IOSExportOptions: Equatable {
    var title: String
    var destination: IOSExportDestination
    var quality: VideoExporter.Quality
    var frameRate: IOSExportFrameRate = .followSource
    var bitrate: IOSExportBitrate = .recommended
    /// 「自定义」码率，单位 Mbps；0 表示还没填，按推荐值算
    var customMbps: Double = 0
    var format: IOSExportFormat = .mp4

    var fileName: String {
        let cleaned = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? L("未命名项目") : cleaned
    }
}

/// 「?」按钮对应的说明主题（分辨率 / 帧率 / 码率 / 格式四行都有）
enum IOSExportHelpTopic: String, Identifiable, CaseIterable {
    case resolution
    case frameRate
    case bitrate
    case format

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resolution: return L("分辨率")
        case .frameRate: return L("帧率")
        case .bitrate: return L("码率")
        case .format: return L("视频格式")
        }
    }

    var body: String {
        switch self {
        case .resolution:
            return L("输出画面的像素尺寸（宽×高），是清晰度的天花板。只能缩不能提：放大会靠插值补像素，画面只会更软，选比源大的档位没有意义。体积大致随像素数线性涨，1080p 的面积是 720p 的 2.25 倍。要存档或留剪辑余量选「原始」或 1080p；只发社交平台，720p 也够。")
        case .frameRate:
            return L("每秒几张画面。这里的档位只降不升：选低于源片的帧率会抽掉多余帧，成片更小更顺，但动作快时容易顿；高于源片的档位不提供，因为不插帧只是把数字标高，画面并不会更顺。「跟随源」= 按源片帧率原样输出。")
        case .bitrate:
            return L("每秒分给画面的数据量，直接决定清晰度和体积：1080p 一般 4–8 Mbps，720p 2–4 Mbps。「推荐」按源片码率和目标像素折算，且不会超过源码率；想文件更小选「更低」（×0.6），要留后期余量选「更高」（×1.6），也可以自己填 Mbps。")
        case .format:
            return L("封装容器，画面编码都是 H.264，两者画质与体积基本一致，差别在「外壳」。MP4 通用性最好，微信、抖音、B 站、网页、Windows 播放器都直接认。MOV 在苹果生态里更顺，Final Cut / QuickTime 友好，但部分平台或网页不认。要上传或发给别人选 MP4；只留着自己继续剪，MOV 更顺手。")
        }
    }
}
