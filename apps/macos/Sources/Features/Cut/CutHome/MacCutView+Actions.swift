import AppKit
import AVFoundation
import SwiftUI
import LeogotoPlayCore

extension MacCutView {
    // MARK: - 动作

    /// V6.10：源素材已经不在了（视频库里删了、外部文件被移动）就不再进编辑台。
    /// 弹框直接给「取消 / 删除」两个选项：点删除就地删掉这个项目，不再二级确认。
    func open(_ project: MacProjectRecord) {
        guard !project.isSourceMissing else {
            missingSourceProject = project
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
