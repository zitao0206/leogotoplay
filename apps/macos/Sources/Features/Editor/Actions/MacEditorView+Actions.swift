import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 动作

    /// V2.7.6：按钮档位式缩放（放大一档分母 ×1.5、缩小一档间隔 ×2，由模型执行），以播放指针为锚点——
    /// 缩放前后指针在屏上的位置不动，同时把偏移夹进新内容范围。
    func zoomTimeline(zoomIn: Bool) {
        if zoomIn {
            model.zoomIn()
        } else {
            model.zoomOut()
        }

        // V2.7.8：缩放以时间轴 00:00 为锚，左边固定不动，只把滚动偏移夹回新范围
        let newPPS = model.pixelsPerSecond
        let maxOffset = max(0, CGFloat(model.outputDuration) * newPPS + timelineInset * 2 - timelineWidth)
        timelineOffset = min(max(0, timelineOffset), maxOffset)
        // 偏移可能没变（onChange 不触发），显式上报一次让缩略图按新档位重建
        model.updateVisibleWindow(offset: timelineOffset)
    }

    /// 内容落点：左端不留余量，片段起点（0.00）永远贴住面板左边，不随缩放漂移
    var timelineInset: CGFloat { MacTimelineView.leadingInset }

    /// Delete 键（V2.8.5）：素材区有选中就先删素材，否则删时间轴上选中的片段
    func handleDeleteKey() {
        if !selectedMaterialIDs.isEmpty {
            deleteSelectedMaterials()
            return
        }
        guard model.isClipSelected, model.currentClipIndex != nil else { return }
        model.deleteClipAtPlayhead()
    }

    /// 添加本地视频：一次可以选多条，全部进素材列表（上不上时间轴由用户拖决定）
    func addVideo() {
        // V2.8.13：一次只能导入一个视频
        guard let url = MacAlerts.chooseVideoFile() else { return }
        importVideos(from: [url])
    }

    /// 逐个把选中的本地文件拷进项目目录，只进素材列表；全部导入后一起选中，方便一次拖上时间轴
    func importVideos(from urls: [URL]) {
        Task {
            isImporting = true
            defer { isImporting = false }
            var imported: [UUID] = []
            var failure: String?
            for url in urls {
                if let material = await model.importMaterial(from: url) {
                    imported.append(material.id)
                } else if failure == nil {
                    failure = model.errorMessage
                }
                model.errorMessage = nil
            }
            // V2.8.10：导入只进素材列表，不上时间轴；要上轨一律靠手动拖（多选后整组一次拖）
            selectedMaterialIDs = Set(imported)
            if !imported.isEmpty {
                show(T("已添加 1 个视频，拖到时间轴即可"))
            }
            if let failure {
                let failed = urls.count - imported.count
                show(failed == urls.count ? failure : T("{1} 个视频导入失败", failed))
            }
        }
    }

    /// Debug 启动参数 `-dropTest <path>`：用 NSItemProvider 模拟一次 Finder 拖入，
    /// 走的就是素材区的 onDrop 处理器（验证 file-url 解析 + 导入链路）。
    func runDropTestIfNeeded() {
        #if DEBUG
        guard let path = UserDefaults.standard.string(forKey: "dropTest") else { return }
        let url = URL(fileURLWithPath: path)
        let provider = NSItemProvider(item: url as NSURL,
                                      typeIdentifier: UTType.fileURL.identifier)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            let accepted = self.handleMaterialFileDrop([provider])
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                let line = "accepted=\(accepted) materials=\(self.model.materials.count) "
                    + "titles=\(self.model.materials.map { $0.title })\n"
                let out = URL(fileURLWithPath: "/tmp/drop_report.txt")
                let old = (try? String(contentsOf: out, encoding: .utf8)) ?? ""
                try? (old + line).write(to: out, atomically: true, encoding: .utf8)
                NSLog("%@", line)
            }
        }
        #endif
    }
}
