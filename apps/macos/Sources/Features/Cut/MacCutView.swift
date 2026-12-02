import AppKit
import AVFoundation
import SwiftUI
import LeogotoPlayCore

/// macOS 剪辑台（V2.0）：深色淡红底，首页三段式 —— 高级工具 / 添加并开始编辑 / 最近编辑。
struct MacCutView: View {
    @EnvironmentObject private var library: LibraryStore
    /// V6.9：高级工具卡片右上角的订阅入口（未订阅才显示）
    @ObservedObject private var subscription = SubscriptionStore.shared

    @State private var toast: String?
    /// 最近编辑的项目（V2.8.6：来自项目存档，每条都是动过时间轴的现场）
    @State private var projects: [MacProjectRecord] = []
    /// 正在改名的项目（V2.9.5：格子右下角「…」里的重命名）
    @State private var renamingProject: MacProjectRecord?
    @State private var renameDraft = ""

    /// 高级工具：macOS 端先把入口摆齐，能力后续逐个接（点只提示）。
    private enum ToolKind: String {
        case split, faceExtract, faceMask, textExtract
    }

    private let tools: [(icon: String, title: String, kind: ToolKind)] = [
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
    }

    private var home: some View {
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
        .task {
            reloadProjects()
            openFirstVideoIfNeeded()
            openToolIfNeeded()
            runLongExportTestIfNeeded()
        }
    }

    /// Debug 启动参数 `-longExportTest <path>`：走一遍「导入素材 → 拖上时间轴 → 导出」，回报时长，
    /// 用来定位长视频导出被截断的问题（不落库、不改草稿）。
    private func log(_ line: String) {
        let url = URL(fileURLWithPath: "/tmp/longexport_report.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
        NSLog("%@", line)
    }

    private func runLongExportTestIfNeeded() {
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
    private func openToolIfNeeded() {
        #if DEBUG
        guard let tool = UserDefaults.standard.string(forKey: "openTool") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            switch tool {
            case "faceMask": MacFaceMaskWindowManager.shared.open(library: library)
            case "faceExtract": MacFaceExtractWindowManager.shared.open()
            case "split": MacVideoSplitWindowManager.shared.open(library: library)
            case "textExtract": MacTextExtractWindowManager.shared.open()
            default: break
            }
        }
        #endif
    }

    /// Debug 启动参数 `-autoOpenFirstVideo YES`：直接打开最近一个视频的剪辑窗口，方便截图与联调。
    private func openFirstVideoIfNeeded() {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "autoOpenFirstVideo") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let project = MacProjectStore.recentProjects().first {
                MacEditorWindowManager.shared.open(projectID: project.id, library: library)
            } else if let item = library.recentVideos.first {
                MacEditorWindowManager.shared.open(
                    source: MacEditorSource(url: item.fileURL, title: item.title, libraryVideoID: item.id),
                    library: library
                )
            }
        }
        #endif
    }

    private func reloadProjects() {
        projects = MacProjectStore.recentProjects()
    }

    /// V6.9：订阅入口——切到侧栏的 Mine，订阅卡片在那儿
    private func openSubscription() {
        UserDefaults.standard.set(MacSection.mine.rawValue, forKey: "tab.selected")
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) })?.makeKeyAndOrderFront(nil)
    }

    private func beginRename(_ project: MacProjectRecord) {
        renameDraft = project.title
        renamingProject = project
    }

    // MARK: - 高级工具

    private var hotTools: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(T("高级工具"))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                // V6.9：原火苗图标换成订阅入口；已订阅只留图标，不再推销
                if subscription.isActive {
                    Image(systemName: "crown.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(MacTheme.accent.opacity(0.92))
                } else {
                    Button {
                        openSubscription()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(T("订阅解锁"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(MacTheme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(MacTheme.accent.opacity(0.18), in: Capsule())
                        .overlay(Capsule().strokeBorder(MacTheme.accent.opacity(0.35), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help(T("订阅解锁全部高级工具"))
                }
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: tools.count),
                spacing: 10
            ) {
                ForEach(tools, id: \.title) { tool in
                    MacToolTile(icon: tool.icon, title: tool.title) {
                        switch tool.kind {
                        case .faceExtract:
                            MacFaceExtractWindowManager.shared.open()
                        case .faceMask:
                            MacFaceMaskWindowManager.shared.open(library: library)
                        case .textExtract:
                            MacTextExtractWindowManager.shared.open()
                        case .split:
                            MacVideoSplitWindowManager.shared.open(library: library)
                        }
                    }
                }
            }
        }
        .padding(18)
        // 高级工具卡片：底部再多留 10pt，让四颗按钮离卡片下沿松一点
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(MacTheme.inkGradient)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [MacTheme.accent.opacity(0.30), .clear],
                            center: .topTrailing,
                            startRadius: 4,
                            endRadius: 320
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(MacTheme.inkStroke, lineWidth: 1)
        )
    }

    // MARK: - 添加 + 开始编辑

    private var startEditCard: some View {
        Button {
            // 新开一个剪辑窗口（先空着，视频从窗口里的素材墙拖进编辑区载入）
            MacEditorWindowManager.shared.open(source: nil, library: library)
        } label: {
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(MacTheme.accent.opacity(0.18))
                    )
                Text(T("开始编辑"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 27)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(MacTheme.surface)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [MacTheme.accent.opacity(0.13), MacTheme.accent.opacity(0.03)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(MacTheme.accent.opacity(0.22), lineWidth: 1)
        )
    }

    // MARK: - 最近编辑

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(T("最近编辑"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(T("{1} 个项目", projects.count))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.45))
            }

            if projects.isEmpty {
                MacEmptyStateView(
                    symbol: "film",
                    title: T("还没有编辑过的项目"),
                    message: T("点上面的「开始编辑」，把素材拖进时间轴，剪完就会留在这里。")
                )
                .frame(height: 200)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(MacTheme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(MacTheme.inkStroke, lineWidth: 1)
                )
            } else {
                // V3.0.3：格子固定正方形 128pt，只有列数随窗口宽度变
                MacSquareGrid(fixedSide: MacRecentProjectCard.side, minSide: 128, maxSide: 128, spacing: 10) {
                    ForEach(projects) { project in
                        MacRecentProjectCard(
                            project: project,
                            onOpen: { open(project) },
                            onDelete: { delete(project) },
                            onRename: { beginRename(project) }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - 动作

    /// V6.10：源素材已经不在了（视频库里删了、外部文件被移动）就不再进编辑台，只提示
    private func open(_ project: MacProjectRecord) {
        guard !project.isSourceMissing else {
            MacAlerts.info(
                title: T("找不到源视频"),
                message: T("源文件不见了，可能已经在视频库里删掉。可以从最近编辑里删除这个项目。")
            )
            return
        }
        MacEditorWindowManager.shared.open(projectID: project.id, library: library)
    }

    private func delete(_ project: MacProjectRecord) {
        guard MacAlerts.confirmDelete(
            title: T("删除「{1}」？", project.title),
            message: T("会连同项目里导入的素材文件、缩略图和整条时间轴现场一起删掉。")
        ) else { return }
        MacProjectStore.remove(project.id)
        reloadProjects()
        toast = T("项目已删除")
    }
}

// MARK: - 高级工具格子

private struct MacToolTile: View {
    let icon: String
    let title: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 28, height: 28)
                    .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.16 : 0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(hovering ? 0.12 : 0.04), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 正方形宫格布局（V3.0.2）

/// 按可用宽度算列数，每格边长 = 该列宽度，因此永远是正方形；窗口拖宽多排一列，拖窄自动回收。
private struct MacSquareGrid: Layout {
    /// 给了就把格子钉死成这个边长，只让列数随宽度变化
    var fixedSide: CGFloat? = nil
    var minSide: CGFloat = 208
    var maxSide: CGFloat = 320
    var spacing: CGFloat = 12

    private struct Metrics {
        let columns: Int
        let side: CGFloat
    }

    /// 同尺寸格子：先按最小边长定列数，边长超过上限再增加列数
    private func metrics(for width: CGFloat) -> Metrics {
        guard width > 0 else { return Metrics(columns: 1, side: fixedSide ?? minSide) }
        if let fixedSide {
            let columns = max(1, Int((width + spacing) / (fixedSide + spacing)))
            return Metrics(columns: columns, side: fixedSide)
        }
        func side(forColumns columns: Int) -> CGFloat {
            (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        }
        var columns = max(1, Int((width + spacing) / (minSide + spacing)))
        var s = side(forColumns: columns)
        if s > maxSide {
            columns = max(1, Int((width + spacing) / (maxSide + spacing)))
            s = side(forColumns: columns)
        }
        return Metrics(columns: columns, side: floor(s * 2) / 2)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minSide
        let m = metrics(for: width)
        let rows = Int(ceil(Double(subviews.count) / Double(m.columns)))
        let height = CGFloat(rows) * m.side + CGFloat(max(0, rows - 1)) * spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = metrics(for: bounds.width)
        let size = ProposedViewSize(width: m.side, height: m.side)
        for (index, subview) in subviews.enumerated() {
            let row = index / m.columns
            let column = index % m.columns
            let origin = CGPoint(
                x: bounds.minX + CGFloat(column) * (m.side + spacing),
                y: bounds.minY + CGFloat(row) * (m.side + spacing)
            )
            subview.place(at: origin, proposal: size)
        }
    }
}

// MARK: - 最近编辑卡片（V2.8.6：一个项目一张卡，缩略图取首条素材的首帧）

private struct MacRecentProjectCard: View {
    let project: MacProjectRecord
    let onOpen: () -> Void
    let onDelete: () -> Void
    let onRename: () -> Void

    /// 卡片边长（正方形，改这一个数就能整体缩放）
    static let side: CGFloat = 128

    @State private var hovering = false
    /// 右下角「…」的小菜单
    @State private var showMenu = false
    /// V6.10：源素材是否已经不在（视频库删了 / 外部文件被移动）
    @State private var sourceMissing = false

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    var body: some View {
        // V3.0.0：每个格子固定正方形（缩略图铺满，标题压在底部渐变上）
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MacTheme.surface)

            cover
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .clipped()

            // V6.10：源片没了就盖一层暗罩 + 「找不到源视频」，记录本身不跟着视频库删
            if sourceMissing {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.black.opacity(0.58))
                VStack(spacing: 4) {
                    Image(systemName: "video.slash")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.62))
                    Text(T("找不到源视频"))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.trailing, 16)
                    Text(Self.relativeFormatter.localizedString(for: project.updatedAt, relativeTo: Date()))
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.trailing, 16)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7)
                .padding(.bottom, 6)
                .padding(.top, 18)
                .background(
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.15), .black.opacity(0.78)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }

            HStack(spacing: 2) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 7, weight: .bold))
                Text(T("{1} 段", project.clips.count))
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(MacTheme.accent, in: Capsule())
            .padding(5)

            Text(project.outputDuration.timecode)
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.black.opacity(0.72), in: Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(5)
        }
        // V3.0.4：显式写死 128×128，内容再怎么撑也不会变成长方形
        .frame(width: MacRecentProjectCard.side, height: MacRecentProjectCard.side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(hovering ? 0.18 : 0.06), lineWidth: 1)
        )
        .overlay(alignment: .bottomTrailing) {
            Button {
                showMenu.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.6))
                    .frame(width: 15, height: 13)
                    .background(Color.white.opacity(hovering ? 0.18 : 0.08),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .buttonStyle(.plain)
            .frame(width: 15, height: 13)
            .padding(5)
            .help(T("重命名 / 删除"))
            .popover(isPresented: $showMenu, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        showMenu = false
                        onRename()
                    } label: {
                        Label(T("重命名"), systemImage: "pencil")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)

                    Button {
                        showMenu = false
                        onDelete()
                    } label: {
                        Label(T("删除"), systemImage: "trash")
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .font(.system(size: 12))
                .padding(6)
                .frame(width: 120)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { hovering = $0 }
        .onAppear { sourceMissing = project.isSourceMissing }
        .onChange(of: project.id) { _ in sourceMissing = project.isSourceMissing }
        .help(sourceMissing ? T("源文件不见了，可能已经在视频库里删掉") : T("继续上次的时间轴现场"))
    }

    @ViewBuilder
    private var cover: some View {
        ZStack {
            Color.white.opacity(0.05)
            if let id = project.coverMaterialID,
               let image = MacProjectStore.thumbnail(for: id) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "film")
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.28))
            }
        }
    }
}
