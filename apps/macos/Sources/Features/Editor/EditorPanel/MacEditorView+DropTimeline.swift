import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 拖进时间轴

    /// 素材 cell 的拖拽载荷：V2.8.13 起一次只带这一个视频
    func dragPayload(for material: MacProjectMaterial) -> String {
        "mat:" + material.id.uuidString
    }

    /// 空编辑区接收拖入（无位置概念，直接按顺序追加）
    func appendDroppedMaterials(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let payload = object as? NSString else { return }
                let ids = self.materialIDs(from: payload as String)
                guard !ids.isEmpty else { return }
                let groupID: UUID? = ids.count > 1 ? UUID() : nil
                DispatchQueue.main.async {
                    self.selectedMaterialIDs = Set(ids)
                    self.model.appendMaterials(ids, groupID: groupID)
                }
            }
        }
        return true
    }

    /// 时间轴里的落点：素材按顺序追加；片段按 x 算插入位置。
    /// V2.8.10：改片段表统一放到下一个 runloop 再动 —— drop 回调里直接改 @Published 的 clips /
    /// 换 AVPlayerItem，会在 SwiftUI 更新视图的过程中重入（多片段时最容易崩），这里先算好落点再异步执行。
    func handleTimelineDrop(payload: String, x: CGFloat) {
        if payload.hasPrefix("clip:") {
            guard let id = UUID(uuidString: String(payload.dropFirst(5))) else { return }
            let pps = Double(model.pixelsPerSecond)
            guard pps > 0 else { return }
            let time = Double(max(0, x + timelineOffset - timelineInset)) / pps
            var insertion = 0
            var cursor = 0.0
            for clip in model.clips {
                if time > cursor + clip.outputDuration / 2 { insertion += 1 }
                cursor += clip.outputDuration
            }
            Task { @MainActor in
                self.model.moveClip(id: id, toInsertionIndex: insertion)
            }
            return
        }
        let ids = materialIDs(from: payload)
        guard !ids.isEmpty else { return }
        let groupID: UUID? = ids.count > 1 ? UUID() : nil
        Task { @MainActor in
            self.selectedMaterialIDs = Set(ids)
            self.model.appendMaterials(ids, groupID: groupID)
        }
    }

    func materialIDs(from payload: String) -> [UUID] {
        let body = payload.hasPrefix("mat:") ? String(payload.dropFirst(4)) : payload
        return body.split(separator: "|").compactMap { UUID(uuidString: String($0)) }
    }
}
