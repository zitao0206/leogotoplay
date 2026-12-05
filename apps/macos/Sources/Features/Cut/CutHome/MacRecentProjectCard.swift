import AppKit
import AVFoundation
import SwiftUI
import LeogotoPlayCore

struct MacRecentProjectCard: View {
    let project: MacProjectRecord
    let onOpen: () -> Void
    let onDelete: () -> Void
    let onRename: () -> Void

    @State var hovering = false
    /// 右下角「…」的小菜单
    @State var showMenu = false
    /// V6.10：源素材是否已经不在（视频库删了 / 外部文件被移动）
    @State var sourceMissing = false
    /// V6.16：卡片封面。异步解析，自定义封面优先，没有就取「当前视频」第一帧
    @State private var coverImage: NSImage?

    /// 相对时间按界面语言走，不再固定 zh_CN（英文界面下曾显示「4分钟前」）
    static var relativeLocale: Locale {
        switch MacLang.current {
        case .zh: return Locale(identifier: "zh_CN")
        case .en: return Locale(identifier: "en_US")
        case .de: return Locale(identifier: "de_DE")
        case .fr: return Locale(identifier: "fr_FR")
        case .es: return Locale(identifier: "es_ES")
        }
    }

    var relativeText: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Self.relativeLocale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: project.updatedAt, relativeTo: Date())
    }

    var body: some View {
        // V6.11：缩略图在上，项目名 + 「段数 · 时长」在下（和参考的最近编辑列表一致），
        // 名字有自己的一行，不会再被缩略图上的渐变和角标挤成「-2 (06)」
        VStack(alignment: .leading, spacing: 6) {
            thumbnail
            Text(project.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 4) {
                Text(T("{1} 段 · {2}", project.clips.count, project.outputDuration.timecode))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(relativeText)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.white.opacity(0.38))
                    .lineLimit(1)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hovering ? Color.white.opacity(0.07) : MacTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(hovering ? 0.16 : 0.06), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { hovering = $0 }
        .onAppear { sourceMissing = project.isSourceMissing }
        .onChange(of: project.id) { _ in sourceMissing = project.isSourceMissing }
        // V6.16：首页 reloadProjects() 后 project 内容会变（比如刚把素材拖上时间轴），
        // 这时封面要按新的「当前视频」重算，不然还挂着旧素材的首帧
        .onChange(of: project) { _ in Task { await loadCover() } }
        // V6.16：进页面就解析封面；自定义封面被清 / 重设时再刷一次
        .task(id: project.id) { await loadCover() }
        .onReceive(NotificationCenter.default.publisher(for: .macProjectCoverChanged)) { note in
            let changedID = note.userInfo?["id"] as? UUID
            guard changedID == nil || changedID == project.id else { return }
            Task { await loadCover() }
        }
        .help(sourceMissing ? T("源文件不见了，可能已经在视频库里删掉") : T("继续上次的时间轴现场"))
    }


    /// 缩略图（16:10）：时长角标、右上角菜单、缺源暗罩都在这一层，名字在下面独立一行
    var thumbnail: some View {
        Color.clear
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .overlay { cover }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                // V6.10：源片没了就整块换成「媒体丢失」，记录本身不跟着视频库删
                if sourceMissing {
                    MacMissingMedia(size: .card)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Text(project.outputDuration.timecode)
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.72), in: Capsule())
                    .padding(5)
            }
        .overlay(alignment: .topTrailing) {
            Button {
                showMenu.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.75))
                    .frame(width: 15, height: 13)
                    .background(Color.black.opacity(hovering ? 0.55 : 0.35),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .buttonStyle(.plain)
            .frame(width: 15, height: 13)
            .padding(5)
            .help(T("重命名 / 删除"))
            .popover(isPresented: $showMenu, arrowEdge: .top) {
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
    }

    @ViewBuilder
    var cover: some View {
        ZStack {
            Color.white.opacity(0.05)
            // V6.16：有设置封面就显示封面，没有则取「当前视频」第一帧
            if let image = coverImage {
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

    /// V6.16：自定义封面优先；没设过取当前视频首帧，缓存缺图时 resolveCover 会从源片现场补抽。
    @MainActor
    private func loadCover() async {
        coverImage = await MacProjectStore.resolveCover(for: project)
    }
}
