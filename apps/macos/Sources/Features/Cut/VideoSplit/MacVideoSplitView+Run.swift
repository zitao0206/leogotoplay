import AppKit
import AVFoundation
import LeogotoPlayCore
import SwiftUI

extension MacVideoSplitView {
    // MARK: 流程

    func autoStartIfNeeded() async {
        guard let debugURL, result == nil, !isProcessing, !isPreparing, sourceURL == nil else { return }
        if let raw = UserDefaults.standard.string(forKey: "videoSplitParts"), let value = Int(raw) {
            parts = min(MacVideoSplitter.maxParts, max(MacVideoSplitter.minParts, value))
        }
        await configure(url: debugURL, autoStart: UserDefaults.standard.bool(forKey: "videoSplitSkipConfirm"))
    }

    @MainActor
    func pickVideo() {
        guard let url = MacAlerts.chooseVideoFile() else { return }
        Task { await configure(url: url, autoStart: false) }
    }

    @MainActor
    func configure(url: URL, autoStart: Bool) async {
        isPreparing = true
        sourceURL = url
        let asset = AVURLAsset(url: url)
        sourceDuration = (try? await asset.load(.duration).seconds) ?? 0
        estimateText = MacVideoSplitter.estimateLabel(
            MacVideoSplitter.estimate(duration: sourceDuration, parts: parts)
        )
        isPreparing = false
        if autoStart {
            start()
        } else if !isTooShort {
            showConfirm = true
        }
    }

    func begin() {
        guard sourceURL != nil, !isTooShort else { return }
        estimateText = MacVideoSplitter.estimateLabel(
            MacVideoSplitter.estimate(duration: sourceDuration, parts: parts)
        )
        showConfirm = true
    }

    func start() {
        guard let url = sourceURL else { return }
        isProcessing = true
        progress = 0
        phaseText = T("准备中…")
        runTask = Task {
            do {
                let res = try await MacVideoSplitter.run(url: url, parts: parts) { value, phase in
                    Task { @MainActor in
                        progress = value
                        phaseText = phase
                    }
                }
                await MainActor.run {
                    isProcessing = false
                    result = res
                    phaseText = ""
                }
            } catch is CancellationError {
                await MainActor.run { isProcessing = false }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func cancelProcessing() {
        runTask?.cancel()
        runTask = nil
        isProcessing = false
        progress = 0
    }

    func preview(_ part: MacSplitPart) {
        guard let url = part.url else { return }
        let player = AVPlayer(url: url)
        self.player = player
        previewPart = part
        player.play()
    }

    func closePreview() {
        player?.pause()
        player = nil
        previewPart = nil
    }

    func closeWindow() {
        closePreview()
        MacVideoSplitter.cleanUp(result)
        onClose()
    }

    func saveToLibrary(_ result: MacSplitResult) {
        guard !isSaving else { return }
        isSaving = true
        Task {
            var saved = 0
            for part in result.parts {
                guard let url = part.url else { continue }
                await MainActor.run { phaseText = T("正在导出到 Library {1} / {2}", part.index, result.parts.count) }
                do {
                    _ = try await library.importExport(fileURL: url, title: "\(result.baseName) \(part.index)")
                    saved += 1
                } catch {
                    await MainActor.run { errorMessage = T("第 {1} 段存入失败：{2}", part.index, error.localizedDescription) }
                    break
                }
            }
            await MainActor.run {
                isSaving = false
                phaseText = ""
                if saved > 0 { showToast(T("已导出到 Library {1} 段", saved)) }
            }
        }
    }

    func exportToFolder(_ result: MacSplitResult) {
        let panel = NSOpenPanel()
        panel.title = T("选择保存文件夹")
        panel.prompt = T("导出到这里")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let dir = panel.url else { return }

        isSaving = true
        Task {
            var exported = 0
            for part in result.parts {
                guard let url = part.url else { continue }
                let dest = dir.appendingPathComponent("\(result.baseName)-\(part.index).mp4")
                do {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: url, to: dest)
                    exported += 1
                } catch {
                    await MainActor.run { errorMessage = T("第 {1} 段导出失败：{2}", part.index, error.localizedDescription) }
                    break
                }
            }
            await MainActor.run {
                isSaving = false
                if exported > 0 {
                    showToast(T("已导出 {1} 个文件", exported))
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
            }
        }
    }

    func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if toastToken == token { toast = nil }
        }
    }
}
