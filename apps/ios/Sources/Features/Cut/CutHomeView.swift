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
        .confirmationDialog(
            pendingRemove.map { L("从最近编辑移除「{1}」？", $0.title) } ?? L("从最近编辑移除？"),
            isPresented: Binding(
                get: { pendingRemove != nil },
                set: { if !$0 { pendingRemove = nil } }
            ),
            titleVisibility: .visible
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

        var title: String { item?.title ?? draft.title ?? L("视频") }
        var duration: Double { item?.duration ?? draft.duration ?? 0 }
        var thumbnailName: String? { item?.thumbnailName ?? draft.thumbnailName }
        var clipCount: Int { max(1, draft.clips.count) }
        var segmentsText: String {
            L("{1} 段", clipCount) + " · " + draft.outputDuration.timecode
        }

        /// 相对时间按界面语言走（照 Mac 端 MacRecentProjectCard 的口径）
        var relativeText: String {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Self.relativeLocale
            formatter.unitsStyle = .short
            return formatter.localizedString(for: draft.updatedAt, relativeTo: Date())
        }

        static var relativeLocale: Locale {
            switch IOSLang.current {
            case .zh: return Locale(identifier: "zh_CN")
            case .en: return Locale(identifier: "en_US")
            case .de: return Locale(identifier: "de_DE")
            case .fr: return Locale(identifier: "fr_FR")
            case .es: return Locale(identifier: "es_ES")
            }
        }
    }

    private var recentEntries: [RecentEntry] {
        EditorDraftStore.recent().map { pair in
            RecentEntry(id: pair.id, draft: pair.draft, item: library.video(with: pair.id))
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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(recentEntries) { entry in
                            recentCard(entry)
                        }
                    }
                    .padding(.vertical, 2)
                    // V6.10：草稿一有写入就换个身份重建，卡片上的段数 / 时长 / 相对时间随之刷新
                    .id(draftCenter.revision)
                }
            }
        }
    }

    /// 最近编辑里的一张卡：照 Mac 端 MacRecentProjectCard 的样子来 ——
    /// 缩略图（右上「…」菜单、右下时长）、一行标题、下面「N 段 · 时长」和相对时间，
    /// 整块套一张圆角卡片；源片没了就把缩略图换成「找不到源视频」。
    private func recentCard(_ entry: RecentEntry) -> some View {
        let missing = entry.item == nil
        return ZStack(alignment: .topTrailing) {
            // 打底的整卡按钮（点哪儿都能进剪辑页）；内容层不吃手势，
            // 「…」单独挂在缩略图上层，点它只弹菜单
            Button {
                if let item = entry.item {
                    // 编辑器载入时会自动还原上次的现场
                    editorSource = .library(item)
                } else {
                    toastMessage = L("源视频已经不在了，这条记录可以移除")
                }
            } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 8) {
                thumbnail(entry, missing: missing)

                Text(entry.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .allowsHitTesting(false)

                HStack(spacing: 6) {
                    Text(entry.segmentsText)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Text(entry.relativeText)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.38))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .allowsHitTesting(false)
            }
            .padding(8)
        }
        .frame(width: 184)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.06), lineWidth: 1)
        )
        .contextMenu {
            if let item = entry.item {
                Button {
                    editorSource = .library(item)
                } label: {
                    Label(L("编辑"), systemImage: "scissors")
                }
            }
            Button(role: .destructive) {
                pendingRemove = entry
            } label: {
                Label(L("从最近编辑移除"), systemImage: "trash")
            }
        }
    }

    /// 缩略图：16:10 的画面 + 右下时长 + 右上「…」；缺源时换成「找不到源视频」
    private func thumbnail(_ entry: RecentEntry, missing: Bool) -> some View {
        ZStack(alignment: .bottomTrailing) {
            // 照 Mac 的写法，用无内在尺寸的 Color.clear 钉 16:10，缩略图放 overlay ——
            // 否则素材自身尺寸会把卡片撑宽、把内边距吃掉
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    ThumbnailView(thumbnailName: entry.thumbnailName, cornerRadius: 10)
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
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .allowsHitTesting(false)

            Text(entry.draft.outputDuration.timecode)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.black.opacity(0.7), in: Capsule())
                .padding(6)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            recentMenu(entry)
                .padding(6)
        }
    }

    /// 缩略图右上角的「…」：编辑 / 从最近编辑移除
    private func recentMenu(_ entry: RecentEntry) -> some View {
        Menu {
            if let item = entry.item {
                Button {
                    editorSource = .library(item)
                } label: {
                    Label(L("编辑"), systemImage: "scissors")
                }
            }
            Button(role: .destructive) {
                pendingRemove = entry
            } label: {
                Label(L("从最近编辑移除"), systemImage: "trash")
            }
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
            editorSource = .temporary(url, title: L("相册视频"))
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
                            ForEach(library.videos) { item in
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
