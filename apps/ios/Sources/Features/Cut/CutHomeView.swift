import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import LeogotoPlayCore

/// V5.0：一键分割视频的 sheet 载体
struct SplitRequest: Identifiable {
    let id = UUID()
    let url: URL?
}

/// V3.5：用 sheet(item:) 承载提取页，避免 sheet 内容闭包拿到过期的 URL 状态
struct TextExtractRequest: Identifiable {
    let id = UUID()
    let url: URL?
}

/// Cut 页：剪辑入口。可以从相册或视频库选视频直接进入编辑器。
struct CutHomeView: View {
    @EnvironmentObject private var library: LibraryStore
    private let config = AppConfig.current
    /// V6.9：高级工具卡片的订阅入口与「已订阅」判断
    @ObservedObject private var subscription = SubscriptionStore.shared

    @State private var photoItem: PhotosPickerItem?
    @State private var editorSource: EditorViewModel.Source?
    @State private var pendingTempURL: URL?
    @State private var showLibraryPicker = false
    @State private var isPreparing = false
    @State private var toastMessage: String?
    /// V3.5：一键提取文字页面
    @State private var textExtractRequest: TextExtractRequest?
    /// V3.6：一键人脸打码页面
    @State private var faceMaskRequest: FaceMaskRequest?
    /// V5.0：一键分割视频页面（替换原「一键视频增强」）
    @State private var splitRequest: SplitRequest?
    /// V3.8：一键提取人脸页面
    @State private var faceExtractRequest: FaceExtractRequest?
    /// V6.10：草稿存储的版本广播 —— 不管在哪一页存了草稿，「最近编辑」都立刻重读
    @ObservedObject private var draftCenter = EditorDraftCenter.shared
    /// V6.10：最近编辑里待移除的一条记录（只删记录，不动视频库）
    @State private var pendingRemove: RecentEntry?
    /// V6.11：待重命名的一条记录，以及重命名弹框输入框里的名字
    @State private var pendingRename: RecentEntry?
    @State private var renameText = ""
    /// V6.16：点开了「找不到源视频」的那条记录 —— 弹居中确认框，可直接删掉这条坏记录
    @State private var pendingMissingSource: RecentEntry?

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                heroCard
                quickActions
                recentSection
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.vertical, 12)
        }
        .background(Theme.canvas)
        // 自愈：清掉旧 bug 遗留的「副本已丢失」相册草稿坏记录（只在真删时广播刷新）；
        // V6.13 再补一轮封面 —— 源片还在但封面快照失效的卡片，从源片现场重抽。
        .onAppear {
            EditorDraftStore.pruneBrokenDrafts()
            repairRecentThumbnails()
        }
        // V6.11：改用系统 alert —— confirmationDialog 在 iPhone 上贴底、在 iPad 上跟着锚点跑，都不居中；
        // alert 由系统铺在屏幕正中央，删除确认和重命名都用这一套。
        .alert(
            pendingRemove.map { L("从最近编辑移除「{1}」？", $0.title) } ?? L("从最近编辑移除？"),
            isPresented: Binding(
                get: { pendingRemove != nil },
                set: { if !$0 { pendingRemove = nil } }
            )
        ) {
            Button(L("移除"), role: .destructive) {
                if let entry = pendingRemove {
                    // V6.10：只删这条编辑记录，视频库里的视频原样保留
                    EditorDraftStore.remove(id: entry.id)
                    toastMessage = L("已从最近编辑移除，视频库里的文件没有动")
                }
                pendingRemove = nil
            }
            Button(L("取消"), role: .cancel) { pendingRemove = nil }
        } message: {
            Text(L("只会去掉这条编辑记录，视频库里的文件和原片都不受影响。"))
        }
        #if DEBUG
        .onAppear {
            // 截图钩子：直接打开「一键提取文字」，并带一个视频库视频进去
            if UserDefaults.standard.bool(forKey: "openTextExtract") {
                let url = library.videos.first?.fileURL
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    textExtractRequest = TextExtractRequest(url: url)
                }
            } else if UserDefaults.standard.bool(forKey: "textExtractPageOnly") {
                textExtractRequest = TextExtractRequest(url: nil)
            }
            // 截图钩子：用测试视频（Documents/face-test.mp4）打开「一键人脸打码」
            if UserDefaults.standard.bool(forKey: "openFaceMaskTest") {
                let testURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("face-test.mp4")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    faceMaskRequest = FaceMaskRequest(url: testURL)
                }
            }
            // 截图钩子：直接弹「删除视频」确认框（取消即可，不会真删）
            if UserDefaults.standard.bool(forKey: "cutDeleteDialog") {
                pendingRemove = recentEntries.first
            }
            // 截图钩子：直接弹「找不到源视频」确认框（取消即可，不会真删）
            if UserDefaults.standard.bool(forKey: "cutMissingSourceDialog") {
                pendingMissingSource = recentEntries.first
            }
            // 截图钩子：直接弹「重命名」输入框（取消即可，不会真的改名）
            if UserDefaults.standard.bool(forKey: "cutRenameDialog") {
                if let first = recentEntries.first {
                    renameText = first.title
                    pendingRename = first
                }
            }
            // 截图钩子：直接打开「一键人脸打码」
            if UserDefaults.standard.bool(forKey: "openFaceMask") {
                let url = library.videos.first?.fileURL
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    faceMaskRequest = FaceMaskRequest(url: url)
                }
            } else if UserDefaults.standard.bool(forKey: "faceMaskPageOnly") {
                faceMaskRequest = FaceMaskRequest(url: nil)
            }
            // 截图 / 调试钩子：用测试视频（Documents/export-test.mp4）直接打开剪辑页（导出面板验证用）
            if UserDefaults.standard.bool(forKey: "openEditorTest") {
                let testURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("export-test.mp4")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    editorSource = .temporary(testURL, title: "测试视频")
                }
            }
            // 截图 / 调试钩子：用测试视频（Documents/split-test.mp4）直接打开「一键分割视频」
            if UserDefaults.standard.bool(forKey: "openSplitTest") {
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let shortURL = docs.appendingPathComponent("split-test.mp4")
                let testURL = FileManager.default.fileExists(atPath: shortURL.path)
                    ? shortURL
                    : docs.appendingPathComponent("face-test.mp4")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    splitRequest = SplitRequest(url: testURL)
                }
            } else if UserDefaults.standard.bool(forKey: "splitPageOnly") {
                splitRequest = SplitRequest(url: nil)
            }
            // 截图钩子：用测试视频（Documents/face-test.mp4）打开「一键提取人脸」
            if UserDefaults.standard.bool(forKey: "openFaceExtractTest") {
                let testURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("face-test.mp4")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    faceExtractRequest = FaceExtractRequest(url: testURL)
                }
            } else if UserDefaults.standard.bool(forKey: "faceExtractPageOnly") {
                faceExtractRequest = FaceExtractRequest(url: nil)
            }
        }
        #endif
        .navigationTitle("Cut")
        .navigationBarTitleDisplayMode(.inline)
        .toast($toastMessage)
        .onChange(of: photoItem) { item in
            guard let item else { return }
            Task { await preparePhoto(item) }
        }
        .sheet(isPresented: $showLibraryPicker) {
            LibraryPickerSheet { item in
                showLibraryPicker = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    editorSource = .library(item)
                }
            }
        }
        .fullScreenCover(item: $textExtractRequest) { request in
            TextExtractView(debugURL: request.url)
        }
        .fullScreenCover(item: $faceMaskRequest) { request in
            FaceMaskView(debugURL: request.url)
                .environmentObject(library)
        }
        .fullScreenCover(item: $splitRequest) { request in
            VideoSplitView(debugURL: request.url)
                .environmentObject(library)
        }
        .fullScreenCover(item: $faceExtractRequest) { request in
            FaceExtractView(debugURL: request.url)
        }
        .fullScreenCover(item: $editorSource, onDismiss: {
            if let url = pendingTempURL {
                VideoImporter.cleanTemporaryFile(at: url)
                pendingTempURL = nil
            }
        }) { source in
            VideoEditorView(source: source)
                .environmentObject(library)
        }
    }

    // MARK: - Hero

    /// V6.9：订阅入口——切到 Me，订阅卡片就在那儿
    private func openSubscription() {
        switchTab(to: .mine)
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(L("高级工具"))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                // V6.9：原「热门工具」的火苗图标换成订阅入口；已订阅就不推销，只留图标。
                if subscription.isActive {
                    Image(systemName: "crown.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Theme.accent.opacity(0.9))
                } else {
                    Button {
                        openSubscription()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(L("订阅解锁"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.accent.opacity(0.18), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.35), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("订阅解锁全部高级工具"))
                }
            }

            // V3.0：原本文案位置换成工具入口，全部待开发，点了只提示。
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                // V3.8：扫出视频里出现过的每张脸，裁成图片
                toolEntry(icon: "person.crop.rectangle", title: L("一键提取人脸")) {
                    faceExtractRequest = FaceExtractRequest(url: nil)
                }
                toolEntry(icon: "face.dashed", title: L("一键人脸打码")) {
                    faceMaskRequest = FaceMaskRequest(url: nil)
                }
                toolEntry(icon: "scissors", title: L("一键分割视频")) {
                    splitRequest = SplitRequest(url: nil)
                }
                toolEntry(icon: "text.viewfinder", title: L("一键提取文字")) {
                    textExtractRequest = TextExtractRequest(url: nil)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                Theme.darkGradient
                RadialGradient(
                    colors: [Theme.accent.opacity(0.35), .clear],
                    center: .topTrailing,
                    startRadius: 4,
                    endRadius: 220
                )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func toolEntry(icon: String, title: String, action: (() -> Void)? = nil) -> some View {
        Button {
            if let action {
                action()
            } else {
                toastMessage = L("{1} · 开发中", title)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        // V6.16：源片被删后点卡片的确认框。ScrollView 已挂 Remove、recentSection 已挂 Rename，
        // 同一视图上链两个 .alert 只有最后一个生效，这里单独挂在 heroCard 这一层，三个框互不覆盖，
        // 且都是系统 alert —— 天然铺在屏幕正中央。
        .alert(
            L("找不到源视频"),
            isPresented: Binding(
                get: { pendingMissingSource != nil },
                set: { if !$0 { pendingMissingSource = nil } }
            )
        ) {
            Button(L("取消"), role: .cancel) { pendingMissingSource = nil }
            Button(L("删除"), role: .destructive) {
                if let entry = pendingMissingSource {
                    // 只删这条编辑记录（连带它的封面 / 相册草稿副本），视频库里的文件不动
                    EditorDraftStore.remove(id: entry.id)
                    toastMessage = L("项目已删除")
                }
                pendingMissingSource = nil
            }
        } message: {
            Text(L("源文件不见了，可能已经在视频库里删掉"))
        }
    }

    // MARK: - 快捷动作

    @ViewBuilder
    private var quickActions: some View {
        // V3.0：只保留「从相册选片」一个入口，整块居中，图标和文字都居中。
        if config.allowsPhotoImport {
            PhotosPicker(selection: $photoItem, matching: .videos, photoLibrary: .shared()) {
                VStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Theme.accent.opacity(0.32))
                        )
                    Text(isPreparing ? L("读取中…") : L("从相册选片"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity)   // 与上方卡片两边对齐
                .padding(.vertical, 16)   // 高度再比上一版多 5pt
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Theme.accentSoftGradient)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Theme.accent.opacity(0.14), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(isPreparing)
        }
    }

    // MARK: - 最近编辑

    /// V6.10：最近编辑是一条独立的编辑记录（存在草稿里），不再等于「视频库最近添加的 8 条」。
    /// 源视频可能已经从视频库删掉，这时 item 为 nil，卡片显示「找不到源视频」占位。
    private struct RecentEntry: Identifiable {
        let id: UUID
        let draft: EditorDraft
        let item: VideoItem?

        /// V6.11：卡片只显示项目名（形如 1205-01）；老草稿的 1205(01) 显示时归一化，
        /// 用户自己改过的名字原样显示。草稿里没存名字时退回素材标题。
        var title: String {
            EditorDraftStore.normalizedProjectName(draft.title ?? item?.title ?? L("视频"))
        }
        /// V6.13：视频库当前封面名和草稿快照可能不同步（视频库重建封面会换 UUID 并删旧图），
        /// 两个候选里优先用文件确实存在的那个；都不在就交给封面自愈从源片重抽。
        var thumbnailName: String? {
            let fm = FileManager.default
            let files = VideoFileStore.shared
            if let name = item?.thumbnailName,
               fm.fileExists(atPath: files.thumbnailURL(named: name).path) { return name }
            if let name = draft.thumbnailName,
               fm.fileExists(atPath: files.thumbnailURL(named: name).path) { return name }
            return item?.thumbnailName ?? draft.thumbnailName
        }

        /// V6.15（2）：项目设过自定义封面就优先显示它（对齐 Mac 端 `MacProjectStore.cover(for:)`）。
        /// 自定义封面在 VideoCoverStore，按 coverKey 存；老草稿没存 key，把 library(id)
        /// 和 temporary(副本路径) 两种历史 key 都试一遍，尽量捞回老封面。
        var customCoverURL: URL? {
            let covers = VideoCoverStore.shared
            var keys: [String] = []
            if let key = draft.coverKey, !key.isEmpty { keys.append(key) }
            keys.append(VideoCoverKeys.library(id))
            if let url = draftVideoURL { keys.append(VideoCoverKeys.temporary(url)) }
            for key in keys {
                if let url = covers.fileURL(for: key) { return url }
            }
            return nil
        }

        /// 相册草稿的源视频落盘 URL；视频库草稿为 nil（用 item.fileURL）
        var draftVideoURL: URL? {
            guard let name = draft.sourceFileName else { return nil }
            return VideoFileStore.shared.draftVideoURL(for: name)
        }

        /// V6.13：封面丢了之后用来现场重抽的源视频。视频库草稿优先用库文件，相册草稿用副本。
        var sourceVideoURL: URL? {
            if let item { return item.fileURL }
            return draftVideoURL
        }

        /// 能否打开继续编辑：视频库源还在，或相册草稿源视频还在
        var hasSource: Bool {
            if let item { return FileManager.default.fileExists(atPath: item.fileURL.path) }
            if let url = draftVideoURL { return FileManager.default.fileExists(atPath: url.path) }
            return false
        }

        /// 构造编辑器来源：视频库走 .library，相册草稿走 .restoredDraft
        var editorSource: EditorViewModel.Source? {
            if let item { return .library(item) }
            if let url = draftVideoURL { return .restoredDraft(url, title: title, draftID: id) }
            return nil
        }
    }

    private var recentEntries: [RecentEntry] {
        EditorDraftStore.recent().map { pair in
            RecentEntry(id: pair.id, draft: pair.draft, item: library.video(with: pair.id))
        }
    }

    /// V6.13：封面自愈。草稿里存的是缩略图文件名快照，视频库重建封面（backfill / 首帧迁移）
    /// 会换掉 UUID 并删掉旧图，缓存清理或老草稿没存快照也会让这个名字失效 ——
    /// 源片明明还在，卡片却一直显示灰底摄像机占位。这里挑出「封面文件不在、源片还在」的记录，
    /// 后台从源片重抽一张写回草稿；写盘广播 revision 后卡片重建，ThumbnailView 就能出图。
    /// 全程不碰源视频、不删任何文件；重抽失败的记录下次进页面会再试一次，不会死循环。
    private func repairRecentThumbnails() {
        let fm = FileManager.default
        let files = VideoFileStore.shared
        let candidates: [(UUID, URL)] = recentEntries.compactMap { entry in
            // V6.15：设过自定义封面的项目直接显示封面，不用再费一次解码抽首帧
            guard entry.customCoverURL == nil else { return nil }
            if let name = entry.thumbnailName,
               fm.fileExists(atPath: files.thumbnailURL(named: name).path) {
                return nil
            }
            guard let url = entry.sourceVideoURL, fm.fileExists(atPath: url.path) else { return nil }
            return (entry.id, url)
        }
        guard !candidates.isEmpty else { return }
        Task.detached(priority: .utility) {
            for (id, url) in candidates {
                guard let name = await ThumbnailService.generateCover(forVideoAt: url, at: 0) else { continue }
                await MainActor.run { EditorDraftStore.setThumbnail(name, for: id) }
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: L("最近编辑"))

            if recentEntries.isEmpty {
                EmptyStateView(
                    symbol: "film",
                    title: L("还没有编辑记录"),
                    message: L("在剪辑台剪过的视频会留在这里，方便接着上次的现场继续。")
                )
                .cardBackground()
            } else {
                // 一行两个，列宽自适应可用宽度，不再横向滚动
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12)
                    ],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(recentEntries) { entry in
                        recentCard(entry)
                    }
                }
                // V6.10：草稿一有写入就换个身份重建，卡片随之刷新
                .id(draftCenter.revision)
            }
        }
        // V6.11：重命名弹框挂在另一层视图上 —— 同一视图上链两个 .alert 只有最后一个生效，
        // 删除确认已经挂在 ScrollView 上，这里单独挂，两个弹框才都能弹出来（依旧屏幕居中）。
        .alert(
            L("重命名"),
            isPresented: Binding(
                get: { pendingRename != nil },
                set: { if !$0 { pendingRename = nil } }
            )
        ) {
            TextField(L("项目名称"), text: $renameText)
                .autocorrectionDisabled()
            Button(L("取消"), role: .cancel) { pendingRename = nil }
            Button(L("保存")) {
                if let entry = pendingRename {
                    let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        EditorDraftStore.rename(id: entry.id, to: name)
                        toastMessage = L("已重命名")
                    }
                }
                pendingRename = nil
            }
        } message: {
            Text(L("给这条编辑记录换个名字，不影响视频库里的文件。"))
        }
    }

    /// 最近编辑里的一张卡：照 Mac 端 MacRecentProjectCard 的样子来 ——
    /// 缩略图 + 右上「…」菜单；V6.11 去掉时长胶囊，只留项目名贴住卡片底边（挂卡片层，不受缩略图 padding 影响）；
    /// 整块套一张圆角卡片，源片没了就把缩略图换成「找不到源视频」。
    private func recentCard(_ entry: RecentEntry) -> some View {
        let missing = !entry.hasSource
        return ZStack(alignment: .topTrailing) {
            // 打底的整卡按钮（点哪儿都能进剪辑页）；内容层不吃手势，
            // 「…」单独挂在缩略图上层，点它只弹菜单
            Button {
                // V6.16：先判源片在不在。editorSource 只看「有没有 item / 草稿文件名」，
                // 文件本身被删时它仍会返回一个指向死路径的 source，直接进编辑器只会再报一次
                // 「Source video not found」—— 缺源一律弹居中确认框，让用户直接删掉这条坏记录。
                if !missing, let source = entry.editorSource {
                    // 编辑器载入时会自动还原上次的现场（视频库 / 相册草稿都支持）
                    editorSource = source
                } else {
                    pendingMissingSource = entry
                }
            } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            thumbnail(entry, missing: missing)
                .padding(8)
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.06), lineWidth: 1)
        )
        // V6.11：时长胶囊去掉，只留项目名贴住卡片底边（挂卡片层，不受缩略图 8pt padding 影响）
        .overlay(alignment: .bottom) {
            HStack {
                Text(entry.title)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.7), in: Capsule())
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .allowsHitTesting(false)
        }
        .contextMenu { recentActions(entry) }
    }

    /// 缩略图：16:10 的画面 + 右上「…」；缺源时换成「找不到源视频」。
    /// V6.11：项目名不在这里，挂在 recentCard 的卡片层贴住底边；时长胶囊已移除。
    private func thumbnail(_ entry: RecentEntry, missing: Bool) -> some View {
        // 照 Mac 的写法，用无内在尺寸的 Color.clear 钉 16:10，缩略图放 overlay ——
        // 否则素材自身尺寸会把卡片撑宽、把内边距吃掉
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                // V6.15（2）：设过封面显示封面，没设过退回当前视频第一帧（缩略图失效会由自愈重抽）
                ProjectCoverView(
                    coverURL: entry.customCoverURL,
                    thumbnailName: entry.thumbnailName,
                    cornerRadius: 10
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if missing {
                    ZStack {
                        Color(hex: 0x1F1518)
                        VStack(spacing: 6) {
                            Image(systemName: "video.slash")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.32))
                            Text(L("找不到源视频"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        .offset(y: -5)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .allowsHitTesting(false)
            .overlay(alignment: .topTrailing) {
                recentMenu(entry)
                    .padding(6)
            }
    }

    /// V6.11：缩略图右上角的「…」只有 Rename / Remove 两项；
    /// 点卡片本身就能继续编辑，不再单列一个 Edit，菜单更短也不容易误触。
    private func recentMenu(_ entry: RecentEntry) -> some View {
        Menu {
            recentActions(entry)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 24, height: 20)
                .background(.black.opacity(0.38),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                // 视觉只有 24×20，命中区往外扩到 ~46pt，手指好按
                .contentShape(Rectangle().inset(by: -11))
        }
        .buttonStyle(.plain)
    }

    /// V6.11：右上角「…」和长按菜单共用这两项。
    /// Remove 走删除确认、Rename 走输入框，两个弹框都由系统 alert 呈现，天然屏幕居中。
    @ViewBuilder
    private func recentActions(_ entry: RecentEntry) -> some View {
        Button {
            // 输入框预填当前项目名；两个 @State 在同一轮里赋值，alert 出现时名字已经就位
            renameText = entry.title
            pendingRename = entry
        } label: {
            Label(L("重命名"), systemImage: "pencil")
        }
        Button(role: .destructive) {
            pendingRemove = entry
        } label: {
            Label(L("移除"), systemImage: "trash")
        }
    }

    // MARK: - 导入

    private func preparePhoto(_ item: PhotosPickerItem) async {
        isPreparing = true
        defer {
            isPreparing = false
            photoItem = nil
        }
        do {
            let url = try await VideoImporter.prepare(from: item)
            pendingTempURL = url
            // V2.0.x：相册导入分配稳定草稿 id，退出时 saveDraft 把源视频落盘，
            // 这条编辑才会出现在「最近编辑」，下次能直接接回现场。
            editorSource = .temporary(url, title: L("相册视频"), draftID: UUID())
        } catch {
            toastMessage = error.localizedDescription
        }
    }

}

// MARK: - 视频库选择器

private struct LibraryPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    let onSelect: (VideoItem) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if library.videos.isEmpty {
                    EmptyStateView(
                        symbol: "film",
                        title: L("视频库是空的"),
                        message: L("先在 List 页导入视频，再回来剪辑。")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                            ForEach(library.videos.filter { !$0.isAudio }) { item in
                                Button {
                                    onSelect(item)
                                } label: {
                                    VideoCard(item: item, showsFolderName: true,
                                              folderName: library.folder(with: item.folderID)?.name)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(Theme.pagePadding)
                    }
                }
            }
            .navigationTitle(L("选择素材"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { dismiss() }
                }
            }
        }
    }
}

private extension View {
    func cardBackground() -> some View {
        self.background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
    }
}

extension EditorViewModel.Source: Identifiable {
    var id: String { url.path + "|" + title }
}
