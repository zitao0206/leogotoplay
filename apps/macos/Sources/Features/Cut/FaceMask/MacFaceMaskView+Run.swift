import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

extension MacFaceMaskView {
    // MARK: 流程

    func autoStartIfNeeded() async {
        guard let debugURL, result == nil, !isProcessing, !isPreparing, sourceURL == nil else { return }
        if let styleRawDebug = UserDefaults.standard.string(forKey: "faceMaskStyle"),
           MacFaceMaskStyle(rawValue: styleRawDebug) != nil {
            styleRaw = styleRawDebug
        }
        await configure(url: debugURL, autoStart: UserDefaults.standard.bool(forKey: "faceMaskSkipConfirm"))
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
        estimateText = MacFaceMasker.estimateLabel(
            MacFaceMasker.estimate(duration: sourceDuration, style: style)
        )
        isPreparing = false
        if autoStart {
            start()
        } else {
            showConfirm = true
        }
    }

    func start() {
        guard let url = sourceURL else { return }
        isProcessing = true
        progress = 0
        phaseText = T("正在定位并遮挡人脸")
        runTask = Task {
            do {
                let res = try await MacFaceMasker.run(url: url, style: style) { value in
                    Task { @MainActor in
                        progress = value
                        phaseText = value > 0.55 ? T("正在重新编码画面") : T("正在定位并遮挡人脸")
                    }
                }
                await MainActor.run {
                    isProcessing = false
                    result = res
                }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    if let maskError = error as? MacFaceMaskError, case .cancelled = maskError { return }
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

    func saveToLibrary(_ result: MacFaceMaskResult) {
        isSaving = true
        let title = T("{1}-打码", result.sourceTitle)
        Task { @MainActor in
            do {
                try await library.importExport(fileURL: result.url, title: title)
                isSaving = false
                showToast(T("已导出到 Library"))
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func exportCopy(_ result: MacFaceMaskResult) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = T("{1}-打码.mp4", result.sourceTitle)
        panel.canCreateDirectories = true
        panel.title = T("导出打码视频")
        panel.prompt = T("导出")
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        isExporting = true
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: result.url, to: dest)
            isExporting = false
            showToast(T("已导出到 {1}", dest.lastPathComponent))
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            isExporting = false
            errorMessage = error.localizedDescription
        }
    }

    func closeCleanup(_ result: MacFaceMaskResult) {
        try? FileManager.default.removeItem(at: result.url)
        onClose()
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
