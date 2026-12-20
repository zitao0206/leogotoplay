import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoCoolKit

extension MacEditorModel {
    // MARK: - 素材是否还在

    /// 素材记的是原文件路径（链接，不复制），所以随时可能被移走 / 删掉：
    /// 每次载入、以及 App 重新回到前台时重算一遍，界面上的「媒体丢失」占位就跟着变。
    func refreshMissingMaterials() {
        var missing: Set<UUID> = []
        for material in materials {
            // 文件在、但读不出来（沙盒没拿到容器外文件的访问权）同样算「拿不到素材」，
            // 不这么判的话界面上看着一切正常，拖到时间轴却毫无反应。
            let path = material.url.path
            if !FileManager.default.fileExists(atPath: path)
                || !FileManager.default.isReadableFile(atPath: path) {
                missing.insert(material.id)
            }
        }
        if missing != missingMaterialIDs {
            missingMaterialIDs = missing
        }
        // 源片全被删掉时，自定义封面也没有对应画面了，一并清理
        dropCoverIfSourceGone()
    }

    func isSourceMissing(_ materialID: UUID) -> Bool {
        missingMaterialIDs.contains(materialID)
    }

    /// 播放头所在那一段的源文件是否已经不在（预览区要盖「媒体丢失」）
    var isPlayheadSourceMissing: Bool {
        guard let anchor = clipAt(currentTime) else { return false }
        guard let sourceID = clips[anchor.index].sourceID else { return false }
        return missingMaterialIDs.contains(sourceID)
    }

    /// 时间轴里至少有一段缺源（导出前要拦一下，否则会导出一条空片）
    var hasMissingFootage: Bool {
        clips.contains { clip in
            guard let sourceID = clip.sourceID else { return false }
            return missingMaterialIDs.contains(sourceID)
        }
    }

    /// 导出按钮的可用状态：有片段、不在导出中、且没有缺源素材
    var canExport: Bool {
        hasClips && !isExporting && !hasMissingFootage
    }

    /// 原文件可能刚被放回 / 又被拿走：重算一遍，缺源的卸掉轨道，回来的补读轨道并重建合成
    func reloadSources() async {
        for material in materials where !isSourceMissing(material.id) {
            if materialTracks[material.id] == nil {
                await loadTracks(for: material)
                loadThumbnail(for: material)
            }
        }
        for material in materials where isSourceMissing(material.id) {
            decoding[material.id] = nil
            materialTracks[material.id] = nil
        }
        guard hasClips else { return }
        // 重新读到的真实时长可能和存档里的不一样（文件被换过 / 存档不准），
        // 先把片段夹进新时长，再重建合成，避免因为总长对不上又被判成缺源
        for index in clips.indices {
            guard let sourceID = clips[index].sourceID,
                  let duration = materialTracks[sourceID]?.duration, duration > 0.05 else { continue }
            let start = min(max(clips[index].start, 0), duration)
            let end = min(max(clips[index].end, 0), duration)
            guard end - start > 0.05 else { continue }
            clips[index].start = start
            clips[index].end = end
        }
        rebuildComposition(preserveTime: currentTime)
    }

    /// 缺源巡检：文件可能在 Finder 里被删、被移动，也可能被放回来。系统不会给「文件消失」的通知，
    /// 编辑器开着的时候每 1.5 秒 stat 一遍，只有结果变了才刷新界面（平时就是几次文件存在性检查，很轻）。
    func startMissingMediaWatch() {
        missingWatchTask?.cancel()
        missingWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !Task.isCancelled else { return }
                let before = self.missingMaterialIDs
                self.refreshMissingMaterials()
                guard before != self.missingMaterialIDs else { continue }
                await self.reloadSources()
            }
        }
    }
}
