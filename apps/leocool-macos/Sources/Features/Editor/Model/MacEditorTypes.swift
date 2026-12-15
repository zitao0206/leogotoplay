import AVFoundation
import Foundation

/// 编辑器数据源（macOS）：视频库视频，或从文件导入的视频。
struct MacEditorSource: Identifiable {
    let id: UUID
    let url: URL
    let title: String
    let libraryVideoID: UUID?
    /// 视频库里记着的时长，第一次进剪辑（还没有草稿）时用它给时间轴垫上真实长度
    let duration: Double?

    init(id: UUID = UUID(), url: URL, title: String, libraryVideoID: UUID?, duration: Double? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.libraryVideoID = libraryVideoID
        self.duration = duration
    }
}

/// 编辑页里的项目素材（V2.8.5）：只属于当前项目，独立于视频库
struct MacProjectMaterial: Identifiable, Equatable {
    let id: UUID
    var url: URL
    var title: String
    var duration: Double
    /// 容器外素材的安全书签（随项目存档一起写回）
    var bookmark: Data? = nil
}

/// 自动恢复也救不回来的导出失败：记录时间轴位置和对应片段，供「跳过该片段」重导
struct MacExportFailure: Equatable {
    let position: Double
    let clipIndex: Int?
    let clipID: UUID?
}
