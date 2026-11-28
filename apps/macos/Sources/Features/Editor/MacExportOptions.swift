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
    var title: String { self == .mp4 ? "MP4（H.264）" : "MOV（H.264）" }
    var shortTitle: String { rawValue.uppercased() }
    var fileType: AVFileType { self == .mp4 ? .mp4 : .mov }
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

    var title: String {
        switch self {
        case .recommended: return T("推荐")
        case .lower: return T("更低")
        case .higher: return T("更高")
        case .custom: return T("自定义")
        }
    }
}

/// 一次导出的全部参数（标题、落地目录、分辨率、帧率、码率、封装格式）
struct MacExportOptions: Equatable {
    var title: String
    var directory: URL
    var quality: VideoExporter.Quality
    var frameRate: MacExportFrameRate = .followSource
    var bitrate: MacExportBitrate = .recommended
    /// 「自定义」码率，单位 Mbps；0 表示还没填，按推荐值算
    var customMbps: Double = 0
    var format: MacExportFormat

    /// 上次用过的目录记在 UserDefaults 里，下次打开还停在那儿
    static let directoryKey = "leogotoplay.mac.exportDirectory"

    static func defaultOptions(title: String) -> MacExportOptions {
        let saved = UserDefaults.standard.string(forKey: directoryKey).map { URL(fileURLWithPath: $0) }
        let dir = saved ?? MacExportPaths.downloads
        return MacExportOptions(
            title: title.isEmpty ? T("未命名项目") : title,
            directory: FileManager.default.fileExists(atPath: dir.path) ? dir : MacExportPaths.downloads,
            quality: ExportSettings.quality,
            frameRate: .followSource,
            bitrate: .recommended,
            customMbps: 0,
            format: .mp4
        )
    }

    var fileName: String {
        let cleaned = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? T("未命名项目") : cleaned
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
