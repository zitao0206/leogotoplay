import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 导出（V2.8.0 起带进度弹框，默认落到「下载」文件夹）

    /// 点导出：先弹配置面板（标题 / 目录 / 分辨率 / 格式）
    /// 点「导出」直接开跑：用上次记住的分辨率/码率/格式，只弹进度框，不再先弹配置面板
    func startQuickExport() {
        guard !model.clips.isEmpty, !model.isExporting else { return }
        startExport(options: model.defaultExportOptions(title: model.title))
    }

    func presentExportConfig() {
        guard !model.clips.isEmpty, !model.isExporting else { return }
        exportDraft = model.defaultExportOptions(title: model.title)
        isExportConfigPresented = true
    }

    /// 确认配置后：进度弹框顶上来，后台按所选分辨率/封装渲染时间轴
    func startExport(options: MacExportOptions) {
        guard !model.clips.isEmpty, !model.isExporting else { return }
        lastExportOptions = options
        MacExportOptions.remember(options)
        model.pause()
        model.exportedURL = nil
        exportErrorText = nil
        isExportSheetPresented = true
        exportTask?.cancel()
        exportTask = Task {
            await runExport(options: options)
            exportTask = nil
        }
    }

    /// 取消导出：真的取消 Task（读写循环里会立刻退出），不是只把弹框关掉
    @MainActor
    func cancelExport() {
        guard model.isExporting else {
            isExportSheetPresented = false
            return
        }
        model.cancelExport()
        exportTask?.cancel()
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
        guard let exported = await model.export(quality: options.quality,
                                                fileType: options.format.fileType,
                                                options: options,
                                                excludingClipID: excludingClipID) else {
            if model.exportCancelled {
                // 用户自己取消的，不要报错，直接把弹框收掉
                model.exportCancelled = false
                exportErrorText = nil
                isExportSheetPresented = false
                return
            }
            // 失败信息放进弹框里，同时清掉全局 alert 的文案，避免两层弹窗叠一起
            exportErrorText = model.errorMessage ?? T("导出失败，请稍后再试")
            model.errorMessage = nil
            model.exportedURL = nil
            return
        }

        let destination = options.destinationURL
        do {
            try moveExportWithScope(exported, to: destination, directory: options.directory)
            model.exportedURL = destination
            exportErrorText = nil
        } catch {
            // 写不进去就别谎报完成：清掉临时路径当成功结果，改成失败态
            model.exportedURL = nil
            exportErrorText = T("无法写入「{1}」：{2}", options.directory.lastPathComponent,
                                error.localizedDescription)
            // 兜底：文件已经渲染好了，让用户当场另存一个位置
            if let saved = saveExportedFile(exported, suggestedName: destination.lastPathComponent) {
                model.exportedURL = saved
                exportErrorText = nil
            }
        }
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
