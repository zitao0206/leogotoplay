import Foundation

/// 偏好设置（UserDefaults 存储；@AppStorage 与这里共用同一批 key）。
public enum ExportSettings {
    public static let qualityKey = "leogotoplay.settings.exportQuality"
    public static let autoSaveToAlbumKey = "leogotoplay.settings.autoSaveToAlbum"
    public static let autoLoopKey = "leogotoplay.settings.autoLoop"

    /// 默认导出清晰度 1080p。
    public static var quality: VideoExporter.Quality {
        let raw = UserDefaults.standard.string(forKey: qualityKey) ?? ""
        return VideoExporter.Quality(rawValue: raw) ?? .p1080
    }
}
