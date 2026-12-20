import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoCoolKit

extension MacEditorModel {
    // MARK: - 素材

    /// 导入一条本地视频进项目（只进素材列表，不自动上时间轴，等用户拖）
    @discardableResult
    func importMaterial(from url: URL) async -> MacProjectMaterial? {
        do {
            let file = try await MacProjectStore.importMaterial(from: url, into: projectID)
            let material = MacProjectMaterial(
                id: file.id,
                url: SecurityScopedMaterials.resolve(file, projectID: projectID),
                title: file.title,
                duration: file.duration,
                bookmark: file.bookmark
            )
            materials.append(material)
            if title == T("未命名项目") { title = file.title }
            await loadTracks(for: material)
            loadThumbnail(for: material)
            persist()
            return material
        } catch {
            errorMessage = T("导入失败：{1}", error.localizedDescription)
            return nil
        }
    }

    func material(id: UUID) -> MacProjectMaterial? {
        materials.first { $0.id == id }
    }

    /// 把素材拖进时间轴：按拖入顺序整段追加（时间轴依次排开）
    func appendMaterials(_ ids: [UUID], groupID: UUID? = nil) {
        let valid = ids.filter { id in
            guard materials.contains(where: { $0.id == id }), let tracks = materialTracks[id] else { return false }
            // 音频素材没有视频轨，但同样能排上时间轴（画面黑场）
            return tracks.videoTrack != nil || tracks.audioTrack != nil
        }
        guard !valid.isEmpty else {
            // 以前这里静默返回，用户只看到「拖不进去」，不知道是源文件读不到
            errorMessage = T("这条素材读不到源文件；右键可重新指定，选中后可删除")
            return
        }
        // 空时间轴没有「每秒像素」可言，拿来换算档位会算出天价放大，这里单独回默认档
        let wasEmpty = clips.isEmpty
        let oldInterval = thumbnailInterval
        // 空时间轴：这一条视频就是缩略图基准（t1 → 间隔 t1/8）
        if wasEmpty, let first = valid.first, let duration = materialTracks[first]?.duration, duration > 0.05 {
            filmAnchorDuration = duration
        }
        pushUndo()
        var appended = false
        for id in valid {
            guard let duration = materialTracks[id]?.duration, duration > 0.05 else { continue }
            clips.append(MacClip(sourceID: id, start: 0, end: duration, groupID: groupID))
            appended = true
        }
        guard appended else {
            _ = undoStack.popLast()
            canUndo = !undoStack.isEmpty
            return
        }
        rebuildComposition(preserveTime: currentTime)
        if wasEmpty {
            setZoomLevel(0)
        } else {
            keepScale(oldInterval)
        }
        persist()
    }

    /// 重新指定素材文件：换 URL + 新书签，重新读轨道、重算缺源、重建合成
    func relink(materialID: UUID, to url: URL) async {
        guard let index = materials.firstIndex(where: { $0.id == materialID }) else { return }
        SecurityScopedMaterials.replace(materialID, with: url)
        materials[index].url = url
        materials[index].bookmark = MacProjectStore.bookmarkData(for: url)
        decoding[materialID] = nil
        materialTracks[materialID] = nil
        materialThumbnails[materialID] = nil
        await loadTracks(for: materials[index])
        loadThumbnail(for: materials[index])
        refreshMissingMaterials()
        if hasClips { rebuildComposition(preserveTime: currentTime) }
        persist()
    }

    /// 删素材：连同引用它的片段一起删。素材只是链接，原文件不动；旧项目里复制进来的副本留给删项目时清。
    func removeMaterials(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        materials.removeAll { ids.contains($0.id) }
        for id in ids {
            SecurityScopedMaterials.stop(id)
            decoding[id] = nil
            materialTracks[id] = nil
            materialThumbnails[id] = nil
        }
        let touchesTimeline = clips.contains { clip in
            guard let sourceID = clip.sourceID else { return false }
            return ids.contains(sourceID)
        }
        if touchesTimeline {
            let oldInterval = thumbnailInterval
            pushUndo()
            clips.removeAll { clip in
                guard let sourceID = clip.sourceID else { return false }
                return ids.contains(sourceID)
            }
            if clips.isEmpty { filmAnchorDuration = nil }
            rebuildComposition(preserveTime: currentTime)
            keepScale(oldInterval)
        }
        // 素材删光了，项目就再没有源片可对应，自定义封面一起清掉
        dropCoverIfSourceGone()
        persist()
    }

    /// 拖到某个位置：把这一位移到 insertionIndex（插入前的下标）
    func moveClip(id: UUID, toInsertionIndex insertionIndex: Int) {
        guard let from = clips.firstIndex(where: { $0.id == id }) else { return }
        var target = min(max(insertionIndex, 0), clips.count)
        if from < target { target -= 1 }
        guard target != from else { return }
        pushUndo()
        let clip = clips.remove(at: from)
        clips.insert(clip, at: min(max(target, 0), clips.count))
        rebuildComposition(preserveTime: currentTime)
        persist()
    }
}

extension MacEditorModel {
    /// 纯音频素材（没有视频轨）：时间轴画音符条、封面按黑场处理
    var audioMaterialIDs: Set<UUID> {
        Set(materialTracks.compactMap { id, tracks in tracks.videoTrack == nil ? id : nil })
    }
}
