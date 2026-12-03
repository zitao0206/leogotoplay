import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 拖进素材区（Finder 文件）

    /// 素材区接 Finder 文件：只认视频，逐个拷进项目目录（跟「添加视频」走同一条导入路径）
    func handleMaterialFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let direct = item as? URL {
                    url = direct
                }
                guard let url else { return }
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }
        group.notify(queue: .main) {
            let videos = urls.filter { isVideoFile($0) }
            guard !videos.isEmpty else {
                show(T("只支持拖入视频文件"))
                return
            }
            importVideos(from: videos)
        }
        return true
    }

    /// 按扩展名判类型：movie 已经覆盖 mp4 / mov / m4v，mkv 之类交给导入器自己报错
    func isVideoFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .audiovisualContent)
    }
}
