import AppKit
import AVFoundation
import SwiftUI
import LeogotoPlayCore

extension MacCutView {
    // MARK: - 动作

    /// V6.10：源素材已经不在了（视频库里删了、外部文件被移动）就不再进编辑台，只提示
    func open(_ project: MacProjectRecord) {
        guard !project.isSourceMissing else {
            MacAlerts.info(
                title: T("找不到源视频"),
                message: T("源文件不见了，可能已经在视频库里删掉。可以从最近编辑里删除这个项目。")
            )
            return
        }
        MacEditorWindowManager.shared.open(projectID: project.id, library: library)
    }

    func delete(_ project: MacProjectRecord) {
        guard MacAlerts.confirmDelete(
            title: T("删除「{1}」？", project.title),
            message: T("会连同项目里导入的素材文件、缩略图和整条时间轴现场一起删掉。")
        ) else { return }
        MacProjectStore.remove(project.id)
        reloadProjects()
        toast = T("项目已删除")
    }
}
