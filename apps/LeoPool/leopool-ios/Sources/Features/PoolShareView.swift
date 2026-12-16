import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import LeogotoPoolKit

struct PoolShareView: View {
    @EnvironmentObject private var model: PoolAppModel

    @State private var showAddSheet = false
    @State private var showFileImporter = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var detail: PoolEntry?
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var confirmDelete = false
    @State private var pendingDeleteIDs: Set<String> = []
    @State private var showFolderLocation = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color.poolBg.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header

                        if let error = model.rootsError {
                            rootErrorCard(error)
                        }

                        if model.entries(for: .share).isEmpty {
                            PoolCard {
                                PoolEmptyHint(
                                    icon: "tray",
                                    title: "池子还是空的",
                                    detail: "从相册或「文件」放进来，会自动发到已配对的设备"
                                )
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 7) {
                                PoolSectionTitle(text: "放进去的 · \(model.entries(for: .share).count)")
                                ForEach(model.entries(for: .share)) { entry in
                                    HStack(spacing: 9) {
                                        PoolFileRow(
                                            entry: entry,
                                            url: model.fileURL(for: entry)
                                        ) {
                                            model.retry(entry)
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            if selecting { toggle(entry) } else { detail = entry }
                                        }

                                        if selecting {
                                            Image(systemName: selection.contains(entry.id)
                                                  ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 21))
                                                .foregroundStyle(selection.contains(entry.id)
                                                                 ? Color.poolAccent : Color.poolInk3)
                                                .contentShape(Rectangle())
                                                .onTapGesture { toggle(entry) }
                                        }
                                    }
                                }
                            }
                        }

                        Text("iPhone 这一版只负责往外放。东西落在 Mac 的池子里，不再自动回传。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.poolInk3)
                            .padding(.top, 2)
                            .padding(.horizontal, 4)
                            .padding(.bottom, 100)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                }

                if selecting { selectionBar } else { fab }
            }
            .navigationTitle("池子")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !model.entries(for: .share).isEmpty {
                        Button(selecting ? "完成" : "选择") {
                            selecting.toggle()
                            if !selecting { selection.removeAll() }
                        }
                    }
                    Menu {
                        Picker("发送后保留", selection: $model.shareRetention) {
                            ForEach(PoolShareRetention.allCases, id: \.self) { policy in
                                Text(policy.title).tag(policy)
                            }
                        }
                        Divider()
                        Button {
                            showFolderLocation = true
                        } label: {
                            Label("查看发送池位置", systemImage: "folder")
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
            }
            .alert(
                "删除选中的 \(pendingDeleteIDs.count) 个文件？",
                isPresented: $confirmDelete
            ) {
                Button("取消", role: .cancel) { pendingDeleteIDs.removeAll() }
                Button("删除", role: .destructive) {
                    model.removeShareEntries(ids: pendingDeleteIDs)
                    pendingDeleteIDs.removeAll()
                    selection.removeAll()
                    selecting = false
                }
            } message: {
                Text("这是个不可撤销的操作，池子里的原件会直接消失。")
            }
            .sheet(isPresented: $showFolderLocation) {
                PoolFolderBrowser(url: model.roots.shareDirectory)
                    .ignoresSafeArea()
            }
            .toolbarBackground(Color.poolBg, for: .navigationBar)
            .sheet(isPresented: $showAddSheet) {
                addSheet
                    .presentationDetents([.height(300)])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $detail) { entry in
                detailSheet(entry)
                    .presentationDetents([.height(340)])
                    .presentationDragIndicator(.visible)
            }
            .task {
                if ProcessInfo.processInfo.arguments.contains("-openAdd") {
                    showAddSheet = true
                }
                if ProcessInfo.processInfo.arguments.contains("-openShareLocation") {
                    showFolderLocation = true
                }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems, maxSelectionCount: 20, matching: .any(of: [.images, .videos]))
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    for item in items { await importPhoto(item) }
                    photoItems = []
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    for url in urls { _ = model.importExternalFile(at: url) }
                }
            }
        }
    }

    // MARK: 多选

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text("已选 \(selection.count) 个")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.poolInk)
            Spacer()
            Button(allSelected ? "取消全选" : "全选") {
                let all = Set(model.entries(for: .share).map(\.id))
                selection = allSelected ? [] : all
            }
            .font(.system(size: 13))
            Button("删除", role: .destructive) {
                guard !selection.isEmpty else { return }
                pendingDeleteIDs = selection
                confirmDelete = true
            }
            .font(.system(size: 13, weight: .semibold))
            .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color.poolCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 12, y: 5)
        .padding(.horizontal, 16)
        .padding(.bottom, 30)
    }

    private var allSelected: Bool {
        let all = Set(model.entries(for: .share).map(\.id))
        return !all.isEmpty && selection == all
    }

    private func toggle(_ entry: PoolEntry) {
        if selection.contains(entry.id) {
            selection.remove(entry.id)
        } else {
            selection.insert(entry.id)
        }
    }

    // MARK: 头部

    private var header: some View {
        PoolCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(model.summaryText)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.poolInk2)
                    Spacer()
                    if model.onlinePeerCount > 0 {
                        PoolPill(text: "\(model.shortName(model.devices[0].name)) 在线", color: .poolGreen)
                    } else {
                        PoolPill(text: "没有在线设备", color: .poolRed)
                    }
                }

                HStack(spacing: 10) {
                    entryButton(icon: "photo.on.rectangle", title: "从相册") {
                        showPhotoPicker = true
                    }
                    entryButton(icon: "folder", title: "从文件") {
                        showFileImporter = true
                    }
                }
            }
        }
    }

    private func entryButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                Text(title)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(Color.poolInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(Color.poolAccent.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func rootErrorCard(_ message: String) -> some View {
        PoolCard {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Color.poolRed)
                VStack(alignment: .leading, spacing: 3) {
                    Text("目录配置有问题")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.poolInk)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.poolInk2)
                }
            }
        }
    }

    // MARK: 悬浮添加

    private var fab: some View {
        Button {
            showAddSheet = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Color.poolAccent)
                .clipShape(Circle())
                .shadow(color: Color.poolAccent.opacity(0.32), radius: 12, x: 0, y: 6)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 20)
        .padding(.bottom, 42)
        .accessibilityLabel("添加文件")
    }

    // MARK: 添加面板

    private var addSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("放进池子")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.poolInk)

            Text("放进去就开始发，落到 `LeoPool/Share` 下按类型归档。")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.poolInk3)

            VStack(spacing: 9) {
                sourceRow(icon: "photo.on.rectangle", color: Color(red: 0.52, green: 0.39, blue: 0.75), title: "从相册选", subtitle: "照片和视频，自动进 Images / Medias") {
                    showAddSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { showPhotoPicker = true }
                }
                sourceRow(icon: "folder", color: Color(red: 0.55, green: 0.42, blue: 0.22), title: "从「文件」选", subtitle: "任意文件，按扩展名归档") {
                    showAddSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { showFileImporter = true }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.poolBg)
    }

    private func sourceRow(icon: String, color: Color, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(color.opacity(0.12))
                    .frame(width: 40, height: 40)
                    .overlay(Image(systemName: icon).foregroundStyle(color))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.poolInk)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.poolInk3)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.poolInk3)
            }
            .padding(12)
            .background(Color.poolCard)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 详情

    private func detailSheet(_ entry: PoolEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.poolAccent.opacity(0.12))
                    .frame(width: 46, height: 46)
                    .overlay(Image(systemName: "doc").foregroundStyle(Color.poolAccent))
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.poolInk)
                        .lineLimit(2)
                    Text(entry.sizeText)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.poolInk3)
                }
            }

            VStack(spacing: 0) {
                infoRow("位置", entry.relativePath, mono: true)
                infoRow("修改时间", entry.modified.formatted(date: .abbreviated, time: .shortened))
                infoRow("状态", statusText(entry))
            }
            .background(Color.poolCard)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 10) {
                ShareLink(item: model.url(for: entry)) {
                    Text("共享")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.poolInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.poolCard)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                Button {
                    pendingDeleteIDs = [entry.id]
                    detail = nil
                    confirmDelete = true
                } label: {
                    Text("移出池子")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.poolRed)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.poolCard)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .background(Color.poolBg)
    }

    private func infoRow(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Color.poolInk3)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 13))
                .foregroundStyle(Color.poolInk)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.poolLine).frame(height: 0.5)
        }
    }

    private func statusText(_ entry: PoolEntry) -> String {
        switch entry.transfer {
        case .idle: return "待发送"
        case .sending(let p): return "正在发送 \(Int(p * 100))%"
        case .sent: return "已发送"
        case .failed(let reason): return "未发送 · \(reason)"
        }
    }

    // MARK: 导入相册

    private func importPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            model.toast = "读取相册内容失败"
            return
        }
        let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
        let stamp = Self.stampFormatter.string(from: Date())
        let name = isVideo ? "VID_\(stamp)" : "IMG_\(stamp)"
        model.importPhotoData(data, preferredName: name, isVideo: isVideo)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f
    }()
}
