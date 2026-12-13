import AppKit
import SwiftUI
import LeogotoPlayCore

extension Notification.Name {
    /// 剪辑窗口关闭：Cut 首页据此刷新「最近编辑」的草稿角标
    static let macEditorWindowClosed = Notification.Name("leogotoplay.mac.editorWindowClosed")
}

/// 剪辑页独立开窗（V2.3）：从 Cut 首页或视频库进剪辑时都新开一个窗口，不再挤在主窗口里。
/// V2.8.6 起窗口的单位是「项目」（MacProjectRecord）：同一个项目已有窗口就把它提到前面。
/// 当前产品策略：全 App 只保留一个剪辑窗口；切换项目时复用同一个 NSWindow，只替换内容。
@MainActor
final class MacEditorWindowManager: NSObject, NSWindowDelegate {
    static let shared = MacEditorWindowManager()

    private struct Entry {
        let window: NSWindow
        let projectID: UUID
        let model: MacEditorModel
    }

    private var current: Entry?

    /// 剪辑窗口的 identifier（键盘监听器按它认窗口）
    static let windowIdentifier = "leogotoplay.editor"


    /// 首页 / 视频库入口：source 为 nil 就是全新空白项目；带视频库视频时复用它已有的项目。
    func open(source: MacEditorSource?, library: LibraryStore) {
        let project: MacProjectRecord
        if let source {
            if let existing = MacProjectStore.project(referencingFileAt: source.url.path) {
                project = existing
            } else {
                project = MacProjectStore.newProject(
                    libraryFile: source.url,
                    title: source.title,
                    videoID: source.libraryVideoID ?? UUID(),
                    fallbackDuration: source.duration ?? 0
                )
                // 新项目当场落盘：关掉窗口它就出现在「最近编辑」里，
                // 不用等用户在时间轴上动一下（只有动过才会走 model.persist()）
                MacProjectStore.save(project)
            }
        } else {
            project = MacProjectStore.newBlankProject()
        }
        present(project, library: library)
    }

    /// 最近编辑入口：按项目 id 还原现场
    func open(projectID: UUID, library: LibraryStore) {
        guard let project = MacProjectStore.project(id: projectID) else { return }
        present(project, library: library)
    }

    private func present(_ project: MacProjectRecord, library: LibraryStore) {
        if let current, current.projectID == project.id {
            current.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // 导出中不能拆掉当前编辑现场：旧 model 一释放，导出任务就断了。
        if let current, current.model.isExporting {
            current.window.makeKeyAndOrderFront(nil)
            showExportBusyAlert(on: current.window)
            return
        }

        let model = MacEditorModel(project: project)

        if let current {
            // 先存档再换内容；旧视图随后会走 onDisappear，再存一次也无妨。
            current.model.persist()
            current.model.player.pause()
            current.model.isPlaying = false

            let window = current.window
            window.title = project.title
            window.contentView = NSHostingView(
                rootView: MacEditorView(model: model)
                    .environmentObject(library)
                    .tint(MacTheme.accent)
            )
            self.current = Entry(window: window, projectID: project.id, model: model)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        // V2.8.2：剪辑窗口不参与系统的「重新打开窗口」恢复，避免下次启动被系统还原出上一次的项目
        window.isRestorable = false
        // V3.0.0：项目名只留在窗口标题栏（编辑页左上角那一处去掉，避免重复）
        window.title = project.title
        // 剪辑窗口的身份标记：空格 / Delete 的键盘监听靠它判断「这个窗口是不是剪辑页」，
        // 窗口标题是项目名，用标题匹配会立刻失效
        window.identifier = NSUserInterfaceItemIdentifier(MacEditorWindowManager.windowIdentifier)
        window.titleVisibility = .visible
        window.subtitle = "LeoCool"
        window.minSize = NSSize(width: 1040, height: 660)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        window.center()
        window.delegate = self

        let root = MacEditorView(model: model)
            .environmentObject(library)
            .tint(MacTheme.accent)

        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        current = Entry(window: window, projectID: project.id, model: model)
    }

    /// 导出期间切换项目会破坏导出任务，明确阻止并把原因告诉用户。
    private func showExportBusyAlert(on window: NSWindow) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = T("当前项目正在导出")
        alert.informativeText = T("请等待导出完成或取消导出后，再打开其他项目。")
        alert.addButton(withTitle: T("好"))
        alert.beginSheetModal(for: window)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if current?.window === window {
            current = nil
        }
        NotificationCenter.default.post(name: .macEditorWindowClosed, object: nil)
    }
}
