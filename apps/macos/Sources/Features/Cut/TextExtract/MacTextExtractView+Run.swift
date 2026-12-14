import AppKit
import AVFoundation
import LeogotoPlayCore
import Speech
import SwiftUI
import Vision

extension MacTextExtractView {
    // MARK: 流程

    func autoStartIfNeeded() async {
        guard let debugURL, result == nil, !isProcessing, !isPreparing, sourceURL == nil else { return }
        if UserDefaults.standard.bool(forKey: "textExtractScreenOnly") {
            includeScreen = true
            includeSpeech = false
        }
        await configure(url: debugURL, autoStart: UserDefaults.standard.bool(forKey: "textExtractSkipConfirm"))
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
        estimateText = MacTextExtractor.estimateLabel(
            MacTextExtractor.estimate(
                duration: sourceDuration,
                includeScreen: includeScreen,
                includeSpeech: includeSpeech
            )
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
        phaseText = T("准备中…")
        runTask = Task {
            do {
                let res = try await MacTextExtractor.run(
                    url: url,
                    includeScreen: includeScreen,
                    includeSpeech: includeSpeech,
                    dedupeText: dedupeText
                ) { value, phase in
                    Task { @MainActor in
                        progress = value
                        phaseText = phase
                    }
                }
                await MainActor.run {
                    isProcessing = false
                    selectedLineIDs.removeAll()
                    result = res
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

    func copyAll(_ result: MacTextExtractResult) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result.plainText, forType: .string)
        showToast(T("已复制 {1} 条文字", result.lines.count))
    }

    func exportTxt(_ result: MacTextExtractResult) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = T("文字提取.txt")
        panel.canCreateDirectories = true
        panel.title = T("导出文字")
        panel.prompt = T("导出")
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try result.stampedText.write(to: dest, atomically: true, encoding: .utf8)
            showToast(T("已导出到 {1}", dest.lastPathComponent))
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            errorMessage = error.localizedDescription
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
