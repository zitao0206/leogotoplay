import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import Vision

extension MacFaceExtractView {
    // MARK: 流程

    func autoStartIfNeeded() async {
        guard let debugURL, result == nil, !isProcessing, !isPreparing else { return }
        isPreparing = true
        fileURL = debugURL
        estimate = await MacFaceExtractor.estimate(url: debugURL, frameInterval: frameInterval)
        isPreparing = false
        if UserDefaults.standard.bool(forKey: "faceExtractSkipConfirm") {
            start()
        } else {
            showConfirm = true
        }
    }

    @MainActor
    func pickVideo() {
        guard let url = MacAlerts.chooseVideoFile() else { return }
        isPreparing = true
        Task { @MainActor in
            fileURL = url
            estimate = await MacFaceExtractor.estimate(url: url, frameInterval: frameInterval)
            isPreparing = false
            showConfirm = true
        }
    }

    func start() {
        guard let url = fileURL else { return }
        isProcessing = true
        progress = 0
        runTask = Task {
            do {
                let res = try await MacFaceExtractor.run(url: url, frameInterval: frameInterval) { value in
                    Task { @MainActor in progress = value }
                }
                await MainActor.run {
                    isProcessing = false
                    result = res
                    exportedCount = nil
                    autoExportIfNeeded(res)
                }
            } catch is CancellationError {
                await MainActor.run { isProcessing = false }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    if let extractError = error as? MacFaceExtractError, case .cancelled = extractError { return }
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

    func export(_ result: MacFaceExtractResult) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = T("导出到这里")
        panel.message = T("选一个文件夹，人脸图会放进里面的子文件夹")
        guard panel.runModal() == .OK, let dir = panel.url else { return }

        isExporting = true
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let folder = dir.appendingPathComponent(T("人脸提取-{1}", stamp.string(from: Date())), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let count = try MacFaceExtractor.write(faces: result.faces, to: folder)
            exportedCount = count
            showToast(T("已导出 {1} 张到「{2}」", count, folder.lastPathComponent))
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            errorMessage = error.localizedDescription
        }
        isExporting = false
    }

    /// Debug 钩子：`-faceExtractExportDir /tmp/face_out` 提取完直接写盘，方便验证导出链路。
    func autoExportIfNeeded(_ result: MacFaceExtractResult) {
        guard let dir = UserDefaults.standard.string(forKey: "faceExtractExportDir") else { return }
        let folder = URL(fileURLWithPath: dir)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let count = try MacFaceExtractor.write(faces: result.faces, to: folder)
            exportedCount = count
            showToast(T("已导出 {1} 张到 {2}", count, folder.lastPathComponent))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if toastToken == token { toast = nil }
        }
    }
}
