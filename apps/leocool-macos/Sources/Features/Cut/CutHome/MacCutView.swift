import AppKit
import AVFoundation
import SwiftUI
import LeogotoCoolKit

struct MacCutView: View {
    @EnvironmentObject var library: LibraryStore
    /// V6.9：高级工具卡片右上角的订阅入口（未订阅才显示）
    @ObservedObject var subscription = LeoCoolSubscription.shared

    @State var toast: String?
    /// 最近编辑的项目（V2.8.6：来自项目存档，每条都是动过时间轴的现场）
    @State var projects: [MacProjectRecord] = []
    /// 正在改名的项目（V2.9.5：格子右下角「…」里的重命名）
    @State var renamingProject: MacProjectRecord?
    @State var renameDraft = ""
    /// 点了源片已经不在的项目：用 SwiftUI alert 问「取消 / 删除」。
    /// 不用 NSAlert：那套模态框在这个窗口上有概率背后不显示、也点不到，用户完全看不到。
    @State var missingSourceProject: MacProjectRecord?

    /// 高级工具：macOS 端先把入口摆齐，能力后续逐个接（点只提示）。
    enum ToolKind: String {
        case split, faceExtract, faceMask, textExtract, batchCompress
    }

    let tools: [(icon: String, title: String, kind: ToolKind)] = [
        ("rectangle.stack.badge.minus", T("一键批量压缩"), .batchCompress),
        ("scissors", T("一键分割视频"), .split),
        ("person.crop.rectangle", T("一键提取人脸"), .faceExtract),
        ("face.dashed", T("一键人脸打码"), .faceMask),
        ("text.viewfinder", T("一键提取文字"), .textExtract)
    ]

    var body: some View {
        // V2.3：进剪辑一律新开一个独立窗口，本页始终停在首页
        home
            .onReceive(NotificationCenter.default.publisher(for: .macEditorWindowClosed)) { _ in
                reloadProjects()
            }
            // 编辑窗口里换了封面：首页卡片当场换图，不用等窗口关掉
            .onReceive(NotificationCenter.default.publisher(for: .macProjectCoverChanged)) { _ in
                reloadProjects()
            }
    }

    var home: some View {
        ScrollView {
            VStack(spacing: 33) {
                hotTools
                startEditCard
                recentSection
            }
            .padding(.horizontal, MacTheme.pagePadding)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .background(MacTheme.canvas)
        // 从 Library 长按「编辑」进来的项目，回到首页时要立刻出现在「最近编辑」里
        .onAppear { reloadProjects() }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.callout)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.82), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
                    .padding(.bottom, 22)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: toast)
        .alert(T("重命名项目"), isPresented: Binding(
            get: { renamingProject != nil },
            set: { if !$0 { renamingProject = nil } }
        )) {
            TextField(T("项目名称"), text: $renameDraft)
            Button(T("取消"), role: .cancel) { renamingProject = nil }
            Button(T("确定")) {
                if let project = renamingProject, !renameDraft.trimmingCharacters(in: .whitespaces).isEmpty {
                    MacProjectStore.rename(project.id, to: renameDraft)
                    reloadProjects()
                    toast = T("已重命名")
                }
                renamingProject = nil
            }
        }
        .alert(T("找不到源视频"), isPresented: Binding(
            get: { missingSourceProject != nil },
            set: { if !$0 { missingSourceProject = nil } }
        ), presenting: missingSourceProject) { project in
            Button(T("取消"), role: .cancel) { missingSourceProject = nil }
            Button(T("删除"), role: .destructive) {
                MacProjectStore.remove(project.id)
                reloadProjects()
                toast = T("项目已删除")
                missingSourceProject = nil
            }
        } message: { _ in
            Text(T("源文件不见了，可能已经在视频库里删掉"))
        }
        .task {
            reloadProjects()
            openFirstVideoIfNeeded()
            openToolIfNeeded()
            runLongExportTestIfNeeded()
        }
    }

    /// Debug 启动参数 `-longExportTest <path>`：走一遍「导入素材 → 拖上时间轴 → 导出」，回报时长，
    /// 用来定位长视频导出被截断的问题（不落库、不改草稿）。
    func log(_ line: String) {
        let url = URL(fileURLWithPath: "/tmp/longexport_report.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
        NSLog("%@", line)
    }

    func runLongExportTestIfNeeded() {
        #if DEBUG
        guard let path = UserDefaults.standard.string(forKey: "longExportTest") else { return }
        Task { @MainActor in
            let url = URL(fileURLWithPath: path)
            let project = MacProjectStore.newBlankProject()
            let model = MacEditorModel(project: project)
            await model.load()
            guard let material = await model.importMaterial(from: url) else {
                log("[longExport] import failed: \(model.errorMessage ?? "-")")
                return
            }
            model.appendMaterials([material.id])
            log("[longExport] material=\(material.duration) timeline=\(model.outputDuration)")

            var options = model.defaultExportOptions(title: "long-export")
            options.directory = FileManager.default.temporaryDirectory
            for quality in [options.quality, .p720] {
                let started = Date()
                guard let out = await model.export(quality: quality,
                                                   fileType: options.format.fileType,
                                                   options: options) else {
                    log("[longExport] quality=\(quality) failed: \(model.errorMessage ?? "-")")
                    model.errorMessage = nil
                    continue
                }
                let exported = (try? await AVURLAsset(url: out).load(.duration))?.seconds ?? -1
                let cost = String(format: "%.1f", Date().timeIntervalSince(started))
                log("[longExport] quality=\(quality) exported=\(exported) cost=\(cost)s path=\(out.path)")
            }
        }
        #endif
    }

    /// Debug 启动参数 `-openTool faceMask|faceExtract|split|textExtract`：直接开对应工具窗口，方便多语言截图。
    func openToolIfNeeded() {
        #if DEBUG
        guard let tool = UserDefaults.standard.string(forKey: "openTool") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            switch tool {
            case "faceMask": MacFaceMaskWindowManager.shared.open(library: library)
            case "faceExtract": MacFaceExtractWindowManager.shared.open()
            case "split": MacVideoSplitWindowManager.shared.open(library: library)
            case "textExtract": MacTextExtractWindowManager.shared.open()
            case "batchCompress": MacBatchCompressWindowManager.shared.open()
            default: break
            }
        }
        #endif
    }

    /// Debug 启动参数 `-autoOpenFirstVideo YES`：直接打开最近一个视频的剪辑窗口，方便截图与联调。
    func openFirstVideoIfNeeded() {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "autoOpenFirstVideo") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let project = MacProjectStore.recentProjects().first {
                MacEditorWindowManager.shared.open(projectID: project.id, library: library)
            } else if let item = library.recentVideos.first {
                MacEditorWindowManager.shared.open(
                    source: MacEditorSource(url: item.fileURL, title: item.title, libraryVideoID: item.id, duration: item.duration),
                    library: library
                )
            }
        }
        #endif
    }

    func reloadProjects() {
        projects = MacProjectStore.recentProjects()
    }

    /// V6.9：订阅入口——切到侧栏的 Mine，订阅卡片在那儿
    func openSubscription() {
        UserDefaults.standard.set(MacSection.mine.rawValue, forKey: "tab.selected")
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) })?.makeKeyAndOrderFront(nil)
    }

    func beginRename(_ project: MacProjectRecord) {
        renameDraft = project.title
        renamingProject = project
    }
}
