import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import LeogotoPoolKit

private enum PoolPoolSegment: String, CaseIterable {
    case share
    case accept

    var title: String {
        switch self {
        case .share: return "Share"
        case .accept: return "Accept"
        }
    }

    static var launchDefault: PoolPoolSegment {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-startPoolSegment"), index + 1 < args.count,
           let parsed = PoolPoolSegment(rawValue: args[index + 1]) {
            return parsed
        }
        return .share
    }
}

private enum PoolPoolRoute: Hashable {
    case shareDevice(String)
    case acceptFolder(String)
}

/// 池子：左右两栏 Share / Accept。
///
/// - Share：只列已配对且在线的设备，点进去是「已经投递给这台设备」的目录；
/// - Accept：按发送方目录列已经收到的文件；添加入口只留在 Share。
struct PoolShareView: View {
    @EnvironmentObject private var model: PoolAppModel

    @State private var segment: PoolPoolSegment = .launchDefault
    @State private var path = NavigationPath()
    @State private var showAddSheet = false
    @State private var showFileImporter = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var didRouteLaunchArgument = false

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .bottomTrailing) {
                Color.poolBg.ignoresSafeArea()

                VStack(spacing: 0) {
                    segmentBar
                    content
                }

                if segment == .share {
                    fab
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: PoolPoolRoute.self) { route in
                switch route {
                case .shareDevice(let id):
                    if let peer = model.peer(id: id) {
                        PoolShareDeviceView(peer: peer)
                    } else {
                        missingDestination
                    }
                case .acceptFolder(let folder):
                    PoolAcceptDeviceView(folderName: folder)
                }
            }
            .sheet(isPresented: $showAddSheet) {
                addSheet
                    .presentationDetents([.height(300)])
                    .presentationDragIndicator(.visible)
            }
            .photosPicker(
                isPresented: $showPhotoPicker,
                selection: $photoItems,
                maxSelectionCount: 20,
                matching: .any(of: [.images, .videos])
            )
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
            .task { routeLaunchArgumentIfNeeded() }
        }
    }

    // MARK: 顶部两栏

    private var segmentBar: some View {
        HStack(spacing: 4) {
            ForEach(PoolPoolSegment.allCases, id: \.self) { item in
                Button {
                    guard segment != item else { return }
                    withAnimation(.easeOut(duration: 0.16)) { segment = item }
                } label: {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(segment == item ? Color.white : Color.poolInk2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if segment == item {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.poolAccent)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(segment == item ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(Color.poolCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.poolLine, lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var content: some View {
        switch segment {
        case .share:
            shareList
        case .accept:
            acceptList
        }
    }

    // MARK: Share

    private var shareList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let error = model.rootsError {
                    rootErrorCard(error)
                }

                if model.onlineShareDevices.isEmpty {
                    PoolCard {
                        PoolEmptyHint(
                            icon: "wifi.slash",
                            title: "没有在线设备",
                            detail: "配对的设备上线后，这里会出现它的投递目录"
                        )
                    }
                } else {
                    ForEach(model.onlineShareDevices) { peer in
                        NavigationLink(value: PoolPoolRoute.shareDevice(peer.id)) {
                            shareDeviceRow(peer)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("只显示已上线设备。放进去的文件会自动投递给当前在线的每一台。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.poolInk3)
                        .padding(.horizontal, 4)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 120)
        }
    }

    private func shareDeviceRow(_ peer: PoolPeer) -> some View {
        let count = model.deliveredCount(for: peer)
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.poolAccent.opacity(0.12))
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: deviceIcon(peer))
                        .font(.system(size: 17))
                        .foregroundStyle(Color.poolAccent)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(model.shortName(peer.name))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.poolInk)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.poolGreen)
                        .frame(width: 6, height: 6)
                    Text("在线 · \(count == 0 ? "等待投递" : "已投递 \(count) 个")")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.poolInk3)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "folder")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.poolInk3)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.poolInk3.opacity(0.8))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.poolCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.poolLine, lineWidth: 0.5)
        )
    }

    private func deviceIcon(_ peer: PoolPeer) -> String {
        let name = peer.name.lowercased()
        if name.contains("mac") || name.contains("book") || name.contains("imac") {
            return "laptopcomputer"
        }
        if name.contains("ipad") { return "ipad" }
        return "iphone"
    }

    // MARK: Accept

    private var acceptList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.acceptGroups.isEmpty {
                    PoolCard {
                        PoolEmptyHint(
                            icon: "tray.and.arrow.down",
                            title: "还没有收到文件",
                            detail: "别的设备发来的文件会按发送方出现在这里"
                        )
                    }
                } else {
                    ForEach(model.acceptGroups) { group in
                        NavigationLink(value: PoolPoolRoute.acceptFolder(group.folderName)) {
                            acceptGroupRow(group)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("Accept 里的文件可以直接重命名、另存为或删除。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.poolInk3)
                        .padding(.horizontal, 4)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 120)
        }
    }

    private func acceptGroupRow(_ group: PoolAcceptGroup) -> some View {
        let peer = model.peer(forAcceptFolder: group.folderName)
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.poolInk.opacity(0.06))
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: "folder")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.poolInk2)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(peer.map { model.shortName($0.name) } ?? group.folderName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.poolInk)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if let peer {
                        Circle()
                            .fill(peer.isOnline ? Color.poolGreen : Color.poolInk3)
                            .frame(width: 6, height: 6)
                    }
                    Text("\(group.entries.count) 个文件")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.poolInk3)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.poolInk3.opacity(0.8))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.poolCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.poolLine, lineWidth: 0.5)
        )
    }

    // MARK: 添加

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
        .padding(.bottom, 24)
        .accessibilityLabel("添加文件")
    }

    private var addSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("放进池子")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.poolInk)

            Text("文件落到 `LeoPool/Share`，自动投递给当前在线的配对设备。")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.poolInk3)

            VStack(spacing: 9) {
                sourceRow(icon: "photo.on.rectangle", color: Color(red: 0.52, green: 0.39, blue: 0.75), title: "从相册选", subtitle: "照片和视频") {
                    showAddSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { showPhotoPicker = true }
                }
                sourceRow(icon: "folder", color: Color(red: 0.55, green: 0.42, blue: 0.22), title: "从「文件」选", subtitle: "任意文件") {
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

    private var missingDestination: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()
            PoolEmptyHint(icon: "questionmark.folder", title: "设备不在了", detail: "它可能已经被解除配对")
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 启动参数

    private func routeLaunchArgumentIfNeeded() {
        guard !didRouteLaunchArgument else { return }
        didRouteLaunchArgument = true
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-openAdd") { showAddSheet = true }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard path.isEmpty else { return }
            if args.contains("-openFirstAccept"), let group = model.acceptGroups.first {
                segment = .accept
                path.append(PoolPoolRoute.acceptFolder(group.folderName))
            } else if args.contains("-openFirstShare"), let peer = model.onlineShareDevices.first {
                path.append(PoolPoolRoute.shareDevice(peer.id))
            }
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

// MARK: - Share 设备目录

private struct PoolShareDeviceView: View {
    let peer: PoolPeer
    @EnvironmentObject private var model: PoolAppModel

    private var entries: [PoolEntry] { model.deliveredEntries(for: peer) }

    var body: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()

            if entries.isEmpty {
                VStack {
                    PoolCard {
                        PoolEmptyHint(
                            icon: "folder",
                            title: "还没有投递记录",
                            detail: "回到 Share 放文件，送达后会出现在这里"
                        )
                    }
                    .padding(.horizontal, 16)
                    Spacer(minLength: 0)
                }
                .padding(.top, 6)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("投递到这台设备的文件 · \(entries.count)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.poolInk3)
                            .padding(.leading, 4)
                            .padding(.bottom, 2)

                        ForEach(entries) { entry in
                            PoolFileRow(entry: entry, url: model.fileURL(for: entry))
                                .contextMenu {
                                    Button {
                                        model.resend(entry, to: peer)
                                    } label: {
                                        Label("再次投递", systemImage: "paperplane")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        model.remove(entry)
                                    } label: {
                                        Label("从 Share 删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 30)
                }
            }
        }
        .navigationTitle(model.shortName(peer.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.poolBg, for: .navigationBar)
    }
}

// MARK: - Accept 设备目录

private struct PoolAcceptDeviceView: View {
    let folderName: String
    @EnvironmentObject private var model: PoolAppModel

    @State private var renameTarget: PoolEntry?
    @State private var renameDraft = ""
    @State private var pendingDelete: PoolEntry?
    @State private var exportEntry: PoolEntry?

    private var group: PoolAcceptGroup? { model.acceptGroup(folder: folderName) }
    private var peer: PoolPeer? { model.peer(forAcceptFolder: folderName) }
    private var title: String {
        peer.map { model.shortName($0.name) } ?? folderName
    }

    var body: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()

            if let group, !group.entries.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(group.entries.count) 个文件")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.poolInk3)
                            .padding(.leading, 4)
                            .padding(.bottom, 2)

                        ForEach(group.entries) { entry in
                            PoolFileRow(entry: entry, url: model.fileURL(for: entry))
                                .contentShape(Rectangle())
                                .contextMenu {
                                    Button {
                                        beginRename(entry)
                                    } label: {
                                        Label("重命名", systemImage: "pencil")
                                    }
                                    Button {
                                        exportEntry = entry
                                    } label: {
                                        Label("另存为", systemImage: "square.and.arrow.down")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        pendingDelete = entry
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 30)
                }
            } else {
                PoolCard {
                    PoolEmptyHint(
                        icon: "tray.and.arrow.down",
                        title: "这个目录是空的",
                        detail: "还没有收到这台设备发来的文件"
                    )
                }
                .padding(.horizontal, 16)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.poolBg, for: .navigationBar)
        .alert("重命名文件", isPresented: renamePresented) {
            TextField("文件名", text: $renameDraft)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("保存") {
                if let target = renameTarget {
                    model.renameAcceptEntry(target, to: renameDraft)
                }
                renameTarget = nil
            }
        } message: {
            Text("只改文件名，文件还留在当前设备目录里。")
        }
        .alert("删除这个文件？", isPresented: deletePresented) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                if let target = pendingDelete {
                    model.removeAcceptEntry(target)
                }
                pendingDelete = nil
            }
        } message: {
            Text("文件会从 Accept 目录里直接删除，不可撤销。")
        }
        .sheet(item: $exportEntry) { entry in
            PoolExportSheet(url: model.fileURL(for: entry))
        }
    }

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )
    }

    private var deletePresented: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )
    }

    private func beginRename(_ entry: PoolEntry) {
        renameDraft = entry.name
        renameTarget = entry
    }
}

// MARK: - 导出到「文件」

private struct PoolExportSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PoolExportPicker(url: url) { dismiss() }
            .ignoresSafeArea()
    }
}

private struct PoolExportPicker: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onFinish: () -> Void

        init(onFinish: @escaping () -> Void) {
            self.onFinish = onFinish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish()
        }
    }
}
