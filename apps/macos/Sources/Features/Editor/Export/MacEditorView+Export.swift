import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 导出（V2.8.0 起带进度弹框，默认落到「下载」文件夹）

    /// 点导出：先弹配置面板（标题 / 目录 / 分辨率 / 帧率 / 码率 / 格式）。
    /// 主按钮和右侧小箭头都走这里 —— 不再「记住上次配置直接开跑」，
    /// 那样用户点导出会看不到配置页，也不知道这一版到底按什么参数导。
    func presentExportConfig() {
        guard !model.clips.isEmpty, !model.isExporting else { return }
        exportDraft = model.defaultExportOptions(title: model.title)
        exportErrorText = nil
        model.exportedURL = nil
        exportPhase = .config
        isCancellingExport = false
        isExportFlowPresented = true
    }

    /// 确认配置后：同一个弹框切到进度页，后台按所选分辨率/封装渲染时间轴
    func startExport(options: MacExportOptions) {
        guard !model.clips.isEmpty, !model.isExporting else { return }
        lastExportOptions = options
        MacExportOptions.remember(options)
        model.pause()
        model.exportedURL = nil
        exportErrorText = nil
        exportPhase = .progress
        isCancellingExport = false
        isExportFlowPresented = true
        exportTask?.cancel()
        exportTask = Task {
            await runExport(options: options)
            exportTask = nil
        }
    }

    /// 取消导出：先把弹框收掉，再真的取消 Task（读写循环里会立刻退出）。
    /// 顺序不能反：先停任务的话 `isExporting` 会从 true 跳到 false，弹框内容先缩一截
    /// （进度条消失）才开始播消失动画，用户看到的就是「取消导出后导出框又闪了一下」。
    @MainActor
    func cancelExport() {
        guard model.isExporting else {
            closeExportFlow()
            return
        }
        // 解除「导出中禁止关闭」的锁，让下面这一步真的能关掉
        isCancellingExport = true
        // 取消不等淡出动画：动画期间任何一次内容重排都会露馅，直接瞬间消失最干净
        closeExportFlow(animated: false)
        model.cancelExport()
        exportTask?.cancel()
    }

    /// 收起导出弹框。
    /// 这里**不能**顺手把 `exportPhase` 改回 `.config`：弹框消失时内容会先切回配置页，
    /// 用户就会看到「取消导出」之后又闪出一个导出框。下次点导出时由 `presentExportConfig()` 重新置成配置页。
    @MainActor
    func closeExportFlow(animated: Bool = true) {
        if animated {
            isExportFlowPresented = false
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { isExportFlowPresented = false }
        }
    }

    /// 坏画面自动恢复失败后：用户确认跳过该片段，用同一套导出参数重跑
    func skipBrokenClipAndExport() {
        guard let clipID = model.pendingExportFailure?.clipID,
              let options = lastExportOptions,
              !model.isExporting else { return }
        model.pendingExportFailure = nil
        exportErrorText = nil
        model.exportedURL = nil
        exportTask?.cancel()
        exportTask = Task {
            await runExport(options: options, excludingClipID: clipID)
            exportTask = nil
        }
    }

    @MainActor
    func runExport(options: MacExportOptions, excludingClipID: UUID? = nil) async {
        model.exportedCompanionURL = nil

        // 纯音频时间轴：勾不勾「音频导出」其实都只有声音，导一遍就够，别出两个同名文件
        let audioOnlyTimeline = model.isAudioOnlyTimeline
        let wantsVideo = options.exportsVideo && !audioOnlyTimeline
        // 音频导出：有音轨就按选择的码率/采样率重编码；没有音轨时生成等长静音文件。
        // 纯音频时间轴即使没勾也照旧只导声音。
        let wantsAudio = options.exportsAudio || audioOnlyTimeline
        let hasTimelineAudio = model.hasExportableAudio

        if wantsVideo {
            guard let exported = await model.export(quality: options.quality,
                                                    fileType: options.format.fileType,
                                                    options: options,
                                                    excludingClipID: excludingClipID) else {
                handleExportFailure()
                return
            }
            var destination = options.destinationURL
            do {
                try moveExportWithScope(exported, to: destination, directory: options.directory)
                model.exportedURL = destination
                exportErrorText = nil
            } catch {
                model.exportedURL = nil
                exportErrorText = T("无法写入「{1}」：{2}", options.directory.lastPathComponent,
                                    error.localizedDescription)
                if let saved = saveExportedFile(exported, suggestedName: destination.lastPathComponent) {
                    model.exportedURL = saved
                    destination = saved
                    exportErrorText = nil
                } else {
                    return
                }
            }
        }

        if wantsAudio {
            let audio: URL?
            if hasTimelineAudio {
                audio = await model.exportAudio(bitrate: options.audioBitrate,
                                                sampleRate: options.audioSampleRate,
                                                format: options.audioFormat)
            } else {
                audio = await model.exportSilentAudio(bitrate: options.audioBitrate,
                                                      sampleRate: options.audioSampleRate,
                                                      duration: model.outputDuration,
                                                      format: options.audioFormat)
            }
            guard let audio else {
                if model.exportCancelled {
                    model.exportCancelled = false
                    exportErrorText = nil
                    model.exportProgress = 0
                    closeExportFlow()
                    return
                }
                if model.exportedURL == nil {
                    exportErrorText = model.errorMessage ?? T("音频导出失败，请稍后再试")
                    model.errorMessage = nil
                }
                return
            }
            let destination = audioOnlyTimeline && model.exportedURL == nil
                ? options.destinationURL.deletingPathExtension().appendingPathExtension(options.audioFormat.fileExtension)
                : options.audioDestinationURL
            do {
                try moveExportWithScope(audio, to: destination, directory: options.directory)
                if model.exportedURL == nil {
                    model.exportedURL = destination
                } else {
                    model.exportedCompanionURL = destination
                }
                exportErrorText = nil
            } catch {
                exportErrorText = T("无法写入「{1}」：{2}", options.directory.lastPathComponent,
                                    error.localizedDescription)
                if let saved = saveExportedFile(audio, suggestedName: destination.lastPathComponent) {
                    if model.exportedURL == nil {
                        model.exportedURL = saved
                    } else {
                        model.exportedCompanionURL = saved
                    }
                    exportErrorText = nil
                }
            }
        }
    }

    /// 导出失败 / 取消的统一收尾（视频、音频两条路径共用）
    @MainActor
    func handleExportFailure() {
        if model.exportCancelled {
            // 用户自己取消的：不报错，把弹框和进度一起清掉，下次点导出还是从配置页开始
            model.exportCancelled = false
            exportErrorText = nil
            model.exportProgress = 0
            closeExportFlow()
            return
        }
        // 失败信息放进弹框里，同时清掉全局 alert 的文案，避免两层弹窗叠一起
        exportErrorText = model.errorMessage ?? T("导出失败，请稍后再试")
        model.errorMessage = nil
        model.exportedURL = nil
    }

    /// 沙盒里写「用户选过的目录」要显式开权限，否则会报「没有访问权限」
    @MainActor
    @discardableResult
    func moveExportWithScope(_ exported: URL, to destination: URL, directory: URL) throws -> Bool {
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        try VideoExporter.moveExport(exported, to: destination)
        return scoped
    }

    /// 备用保存面板：目录没权限时把渲染好的临时文件搬到用户此刻选的位置
    @MainActor
    func saveExportedFile(_ source: URL, suggestedName: String) -> URL? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.message = T("选择保存位置")
        panel.prompt = T("保存")
        guard panel.runModal() == .OK, let target = panel.url else { return nil }
        do {
            try VideoExporter.moveExport(source, to: target)
            MacExportOptions.rememberDirectory(target.deletingLastPathComponent())
            return target
        } catch {
            exportErrorText = error.localizedDescription
            return nil
        }
    }

    func show(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast == text { toast = nil }
        }
    }
}
