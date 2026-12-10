import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

enum MacAlerts {
    /// 用 NSSavePanel 选一个导出位置。
    @MainActor
    static func chooseSaveURL(suggestedName: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = T("保存导出视频")
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.mpeg4Movie]
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 上一次选择框关掉的时刻：用来吃掉「关框那一下顺带又点到按钮」造成的二次弹框
    @MainActor private static var lastPanelClosedAt: Date?
    @MainActor private static var isPanelOpen = false

    /// 媒体文件「另存为」：保留原扩展名，让用户选一个本地落点。
    @MainActor
    static func chooseSaveMediaURL(suggestedName: String, fileExtension: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = T("另存为…")
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        if let type = UTType(filenameExtension: fileExtension) {
            panel.allowedContentTypes = [type]
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 用 NSOpenPanel 选一个本地视频。
    /// V6.7：加两道锁防重入 —— 选择框正开着时再调直接返回 nil；刚关掉 1.2 秒内的再次调用也忽略。
    /// 首次启动时窗口还没拿到 key，点「添加视频」开的框关掉后，同一个点击容易穿透到按钮上，
    /// 结果框刚关又弹一个；这两道锁就是拦这种情况。
    @MainActor
    static func chooseVideoFile() -> URL? {
        if isPanelOpen {
            print("[import] 选择框已打开，忽略重复调用")
            return nil
        }
        if let closedAt = lastPanelClosedAt, Date().timeIntervalSince(closedAt) < 1.2 {
            print("[import] 选择框刚关掉，忽略穿透点击")
            return nil
        }
        // 开框前先把 App 和窗口抢成 key：首启动窗口还不是 key 时，关框的点击容易穿透回按钮
        NSApp.activate(ignoringOtherApps: true)
        NSApp.keyWindow?.makeKeyAndOrderFront(nil)
        isPanelOpen = true
        defer {
            isPanelOpen = false
            lastPanelClosedAt = Date()
        }
        let panel = NSOpenPanel()
        panel.title = T("选择要导入的视频")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 批量压缩用：一次选多个本地视频。带和单选同样的防重入锁。
    @MainActor
    static func chooseVideoFiles() -> [URL] {
        if isPanelOpen { return [] }
        if let closedAt = lastPanelClosedAt, Date().timeIntervalSince(closedAt) < 1.2 { return [] }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.keyWindow?.makeKeyAndOrderFront(nil)
        isPanelOpen = true
        defer {
            isPanelOpen = false
            lastPanelClosedAt = Date()
        }
        let panel = NSOpenPanel()
        panel.title = T("选择要压缩的视频（可多选）")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// 批量压缩用：选一个目标文件夹（可新建）。
    @MainActor
    static func chooseOutputDirectory() -> URL? {
        if isPanelOpen { return nil }
        if let closedAt = lastPanelClosedAt, Date().timeIntervalSince(closedAt) < 1.2 { return nil }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.keyWindow?.makeKeyAndOrderFront(nil)
        isPanelOpen = true
        defer {
            isPanelOpen = false
            lastPanelClosedAt = Date()
        }
        let panel = NSOpenPanel()
        panel.title = T("选择保存文件夹")
        panel.prompt = T("选这里")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 视频库支持导入的类型：视频 + 音频（MP3 等只读，不进剪辑页）。
    @MainActor
    private static var libraryMediaTypes: [UTType] {
        // m4a 有的系统版本不认 .mpeg4Audio 这个 UTType，按扩展名再兜一条，别在面板里灰掉
        var types: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .audio, .mp3,
                               .wav, .mpeg4Audio, .aiff, .appleProtectedMPEG4Audio]
        if let m4a = UTType(filenameExtension: "m4a") { types.append(m4a) }
        return types
    }

    /// 视频库批量导入：一次选多个视频 / 音频。带和单选同样的防重入锁。
    @MainActor
    static func chooseLibraryMediaFiles() -> [URL] {
        if isPanelOpen { return [] }
        if let closedAt = lastPanelClosedAt, Date().timeIntervalSince(closedAt) < 1.2 { return [] }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.keyWindow?.makeKeyAndOrderFront(nil)
        isPanelOpen = true
        defer {
            isPanelOpen = false
            lastPanelClosedAt = Date()
        }
        let panel = NSOpenPanel()
        panel.title = T("选择要导入的视频或音频（可多选）")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = libraryMediaTypes
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// 视频库导入：视频 + 音频（MP3 等只读，不进剪辑页）。同样带防重入的锁。
    @MainActor
    static func chooseLibraryMediaFile() -> URL? {
        if isPanelOpen { return nil }
        if let closedAt = lastPanelClosedAt, Date().timeIntervalSince(closedAt) < 1.2 { return nil }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.keyWindow?.makeKeyAndOrderFront(nil)
        isPanelOpen = true
        defer {
            isPanelOpen = false
            lastPanelClosedAt = Date()
        }
        let panel = NSOpenPanel()
        panel.title = T("选择要导入的视频或音频")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = libraryMediaTypes
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// V6.10：纯提示（例如「找不到源视频」）
    @MainActor
    static func info(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: T("知道了"))
        alert.alertStyle = .informational
        alert.runModal()
    }

    @MainActor
    static func confirmDelete(title: String, message: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: T("删除"))
        alert.addButton(withTitle: T("取消"))
        alert.alertStyle = .warning
        return alert.runModal() == .alertFirstButtonReturn
    }
}


// MARK: - Library 列表行（V3.0.0：对齐 iOS 的一行一条式布局）

/// 文件夹行：图标 + 名字 + 「N 个视频 · M 个文件夹」+ 右侧箭头
