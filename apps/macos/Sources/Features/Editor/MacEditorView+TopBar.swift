import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 空白处点击

    /// 点空白处：素材选中态、时间轴片段选中态一起清掉。
    /// 原来这里还有一条顶栏（时间码 / 空白项目角标 / 载入转圈），播放条和画面里已经各有对应的
    /// 展示，顶栏整行去掉，剪辑区直接顶到窗口最上面。
    func clearSelections() {
        if !selectedMaterialIDs.isEmpty {
            selectedMaterialIDs.removeAll()
        }
        if model.isClipSelected {
            model.isClipSelected = false
        }
    }

    /// 选中素材时同步取消时间轴片段选中：素材与片段只能有一边处于选中态。
    func selectMaterials(_ ids: Set<UUID>) {
        selectedMaterialIDs = ids
        if !ids.isEmpty, model.isClipSelected {
            model.isClipSelected = false
        }
    }
}
