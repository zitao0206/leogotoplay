import AppKit
import Combine
import Foundation
import LeogotoDropKit
import SwiftUI

/// 主窗口的三个模块。Message 已收进 Drop 的第三栏，不再单独占侧栏。
enum DropRoute: String, CaseIterable, Identifiable {
    case drop
    case devices
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .drop: return DropL("传输")
        case .devices: return DropL("设备")
        case .settings: return DropL("设置")
        }
    }

    var systemImage: String {
        switch self {
        case .drop: return "folder"
        case .devices: return "laptopcomputer"
        case .settings: return "gearshape"
        }
    }
}

/// Drop 第三栏顶部的三个视角：投递、接收、消息。
///
/// 三者共用同一台当前设备；消息不再单独占一组二级 Tab。
enum DropBoardTab: String, CaseIterable, Identifiable {
    case deliver
    case accept

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deliver: return DropL("发件箱")
        case .accept: return DropL("收件箱")
        }
    }
}

/// Drop 第三栏的两个视角：文件列表，或当前设备的消息对话。
enum DropDetailTab: String, CaseIterable, Identifiable {
    case files
    case message

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files: return "Files"
        case .message: return "Message"
        }
    }

    var systemImage: String {
        switch self {
        case .files: return "doc.on.doc"
        case .message: return "bubble.left.and.bubble.right"
        }
    }
}

/// 列表当前看的是池子，还是某台设备的目录视角。
enum DropScope: Hashable {
    case drop
    /// Share 下面按设备看：只列已经投递到这台设备的文件。
    case shareDevice(String)
    /// Accept 下面按设备看：只列它发给我的文件。
    case device(String)

    /// Accept 设备 ID。Share 视角不用这个，避免两边的目录混在一起。
    var deviceID: String? {
        if case .device(let id) = self { return id }
        return nil
    }

    var shareDeviceID: String? {
        if case .shareDevice(let id) = self { return id }
        return nil
    }
}

/// 应用组合根：把目录、消息、定时、同步四块接起来，并持有界面选中态。
@MainActor
final class DropAppState: ObservableObject {
    let folderAccess: DropFolderAccess
    let library: DropLibrary
    let messages: DropMessageStore
    let timed: DropTimedQueue
    let sync: DropSyncEngine
    let settings: DropSettingsStore
    /// 待发送列表：文字和文件混排，离线也先落在本地，设备上线后自动发出去。
    let outbox = DropOutboxStore()

    @Published var route: DropRoute = .drop
    /// 同一设备的发送首页与发件箱共用 deliver 视角。
    @Published private(set) var showingQueue = false
    @Published private(set) var boardTab: DropBoardTab = .deliver {
        didSet { UserDefaults.standard.set(boardTab.rawValue, forKey: Self.lastBoardKey) }
    }
    private static let lastBoardKey = "leodrop.mac.lastBoardTab"
    /// Drop 第三栏当前看文件，还是看这台设备的消息。
    @Published private(set) var detailTab: DropDetailTab = .files
    private static let lastTargetKey = "leodrop.mac.lastTransferTarget"
    /// Drop 里有新收到、还没点开过的文件。
    @Published private(set) var hasUnreadDropFiles = false
    /// 已经看过的收件文件 ID，跨重启保留。
    private var seenIncomingIDs: Set<String> = []
    private var hasIncomingBaseline = false
    /// 刚导入、还没走完投递的文件。只影响当前设备视角的列表显示。
    @Published private(set) var pendingSharePaths: [String: Set<String>] = [:]
    /// nil 表示「全部文件」。
    @Published var selectedFolder: String?
    @Published var scope: DropScope = .drop
    @Published var selectedFileID: String?
    /// 当前选中的这一行来自 `Accept` 还是 `Share`。分组视图里两种行混在一屏，
    /// 不能靠「当前在哪个目录」推断了，得跟着选中行走。
    @Published var selectingIncoming = false
    @Published var draft = ""
    /// 侧栏置顶的设备。只改这一端的排列和标记，不写进设备台账。
    @Published private(set) var pinnedDeviceIDs: [String] = []
    /// 消息页当前对话的设备 ID。nil 时自动落到第一台在线/已配对设备。
    @Published var selectedMessageDeviceID: String?
    @Published var toast: String?
    @Published var showingPairing = false
    /// 给某台远端设备起备注名。只在这一端生效，接收目录会跟着改。
    @Published var renamingDeviceID: String?
    @Published var renameDeviceDraft = ""

    /// 定时信箱在目录树里的伪路径。
    static let timedFolderKey = "__timed"
    /// 收件区在目录树里的伪路径前缀，后面接 deviceID，指向 `~/LeoDrop/Accept` 里那一台送来的。
    static let incomingPrefix = "__incoming:"
    /// 老版本收下、没记来源的那批。
    static let unassignedIncomingKey = "__incoming"
    private static let seenIncomingKey = "leodrop.drop.seenIncomingIDs.v1"
    private static let pinnedDevicesKey = "leodrop.mac.pinnedDevices.v1"

    static func incomingKey(deviceID: String) -> String { incomingPrefix + deviceID }

    init() {
        let access = DropFolderAccess()
        let paths = DropPaths(shareRoot: access.shareURL, acceptRoot: access.acceptURL)
        let library = DropLibrary(paths: paths)
        let messages = DropMessageStore(
            paths: paths,
            deviceID: library.localDevice.id,
            deviceName: library.localDevice.name
        )
        let timed = DropTimedQueue(paths: paths)
        let sync = DropSyncEngine(library: library, messages: messages)

        self.folderAccess = access
        self.library = library
        self.messages = messages
        self.timed = timed
        self.sync = sync
        self.settings = DropSettingsStore.shared
        outbox.attach(sync: sync)
        outbox.onRevoked = { [weak self] in self?.toast = DropFileAccess.revoked.localizedDescription }

        if let saved = UserDefaults.standard.stringArray(forKey: Self.pinnedDevicesKey) {
            pinnedDeviceIDs = saved
        }

        if let saved = UserDefaults.standard.stringArray(forKey: Self.seenIncomingKey) {
            seenIncomingIDs = Set(saved)
            hasIncomingBaseline = true
        }

        // 到点揭示后发通知；迟到的不补发，只把文件放进去。
        timed.onReveal = { item, wasLate in
            guard !wasLate else { return }
            DropNotifier.shared.notify(
                title: DropL("定时投递到了"),
                body: DropL("“%@” 已经放进池子。", item.name)
            )
        }

        forwardNestedChanges()
        folderAccess.$acceptURL
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] url in
                Task { @MainActor [weak self] in
                    await self?.library.updateAcceptRoot(url)
                    await self?.start()
                }
            }
            .store(in: &nestedObservers)
    }

    // MARK: - 嵌套状态转发

    /// `library` / `sync` / `messages` / `timed` 都是独立的 `ObservableObject`，
    /// 被本类持有。SwiftUI 不会替我们穿透这层持有关系——只观察 `DropAppState`
    /// 的视图收不到它们的更新（表现为文件列表停在旧行数）。
    /// 这里把它们的 `objectWillChange` 转成自身的，界面才会跟着扫描结果刷新。
    private var nestedObservers: [AnyCancellable] = []

    private func forwardNestedChanges() {
        let publishers = [
            folderAccess.objectWillChange,
            library.objectWillChange,
            sync.objectWillChange,
            messages.objectWillChange,
            timed.objectWillChange,
            outbox.objectWillChange,
        ]
        for publisher in publishers {
            publisher
                .sink { [weak self] _ in
                    Task { @MainActor in self?.objectWillChange.send() }
                }
                .store(in: &nestedObservers)
        }

        library.$remoteDevices
            .receive(on: DispatchQueue.main)
            .sink { [weak self] devices in
                Task { @MainActor in
                    await self?.outbox.updateAvailability(devices)
                }
            }
            .store(in: &nestedObservers)

        library.$incoming
            .receive(on: DispatchQueue.main)
            .sink { [weak self] files in
                Task { @MainActor in self?.refreshDropUnread(files) }
            }
            .store(in: &nestedObservers)

        messages.$messages
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self,
                          self.route == .drop,
                          self.boardTab == .accept,
                          let target = self.currentDropDeviceID else { return }
                    // 人就在收件箱里，新到的东西立刻算看过；但先让红点亮一下，
                    // 否则“有未读”永远看不见。
                    try? await Task.sleep(for: .seconds(2))
                    guard self.route == .drop,
                          self.boardTab == .accept,
                          self.currentDropDeviceID == target else { return }
                    self.messages.markRead(from: target)
                }
            }
            .store(in: &nestedObservers)
    }

    /// 点模块栏统一走这里：进 Drop 清文件红点。消息红点在第三栏切到 Message 时清。
    func open(_ route: DropRoute) {
        self.route = route
        if route == .drop {
            markDropRead()
        }
    }

    /// 菜单栏「全部」等入口：直接落到 Drop 的接收栏。
    /// Message 已经是独立标签页之外的历史概念，收件箱里文本和文件混排。
    func showMessageTab() {
        route = .drop
        selectInitialDropDeviceIfNeeded()
        selectBoardTab(.accept)
    }

    // MARK: - Drop 新文件红点

    /// 第一次启动把已有的收件当成基线；之后只有真正新进来的文件才亮红点。
    private func establishIncomingBaselineIfNeeded() {
        guard !hasIncomingBaseline else { return }
        hasIncomingBaseline = true
        seenIncomingIDs = Set(library.incoming.map(\.id))
        persistSeenIncoming()
    }

    private func refreshDropUnread(_ files: [DropFile]) {
        guard hasIncomingBaseline else { return }
        let current = Set(files.map(\.id))
        seenIncomingIDs.formIntersection(current)
        if route == .drop && boardTab == .accept && isIncomingScope {
            markDropRead()
        } else {
            hasUnreadDropFiles = !current.isSubset(of: seenIncomingIDs)
        }
    }

    func unreadItems(for id: String) -> Int {
        threadUnreadCount(for: id) + library.incomingFiles(from: id).filter { !seenIncomingIDs.contains($0.id) }.count
    }

    func markDropRead() {
        guard boardTab == .accept, isIncomingScope else { return }
        seenIncomingIDs.formUnion(filesInScope.map(\.id))
        persistSeenIncoming()
        hasUnreadDropFiles = library.incoming.contains { !seenIncomingIDs.contains($0.id) }
    }

    private func persistSeenIncoming() {
        UserDefaults.standard.set(Array(seenIncomingIDs), forKey: Self.seenIncomingKey)
    }

    // MARK: - 启动

    private var hasStarted = false

    /// 幂等：主窗口和菜单栏弹层都会调，只真正启动一次。
    func start() async {
        guard !hasStarted else { return }
        guard !folderAccess.needsAuthorization else {
            route = .drop
            return
        }
        hasStarted = true
        await library.start()
        selectInitialDropDeviceIfNeeded()
        establishIncomingBaselineIfNeeded()
        timed.start()
        sync.start()
        sync.refreshBlockingReason()
        await outbox.flush(onlineDevices: library.remoteDevices)
        #if DEBUG
        // 联调：-localName <名字> 等价于在设备页改一次本机名称。
        let launchArgs = ProcessInfo.processInfo.arguments
        if let index = launchArgs.firstIndex(of: "-localName"), index + 1 < launchArgs.count {
            renameLocalDevice(launchArgs[index + 1])
        }
        // 联调：-aliasFirstDevice=<名字> 等价于在设备卡上给第一台设备改名。
        // 用等号写法，避免 open --args 把后面的值当成待打开的文件。
        if let alias = launchArgs.first(where: { $0.hasPrefix("-aliasFirstDevice=") })?
            .dropFirst("-aliasFirstDevice=".count),
           let device = library.remoteDevices.first(where: { !$0.isLocal }) {
            library.renameDevice(id: device.id, to: String(alias))
        }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-openDevices") {
            route = .devices
        }
        if ProcessInfo.processInfo.arguments.contains("-openMessages") {
            showMessageTab()
        }
        if ProcessInfo.processInfo.arguments.contains("-openSettings") {
            route = .settings
        }
        #if DEBUG
        // 截图/联调：直接落到某台设备的 Share 视角，忽略在线状态。
        if let raw = ProcessInfo.processInfo.arguments
            .first(where: { $0.hasPrefix("-openShareDevice=") })?
            .dropFirst("-openShareDevice=".count) {
            route = .drop
            selectShareDevice(String(raw))
        }
        #endif
        #if DEBUG
        // 联调：-pushFile=<Share 相对路径>，等发现完成后推给第一台已配对设备。
        if let relative = ProcessInfo.processInfo.arguments
            .first(where: { $0.hasPrefix("-pushFile=") })?
            .dropFirst("-pushFile=".count) {
            Task { [weak self] in
                // 等 Bonjour 发现完成，避免启动瞬间设备列表还是空的。
                for _ in 0..<25 {
                    if let device = self?.library.remoteDevices.first(where: { !$0.isLocal && $0.isOnline }) {
                        await self?.sync.pushFiles([String(relative)], to: device.id, force: true)
                        return
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }
        #endif
        #if DEBUG
        // 联调：-selectMessageDevice=<deviceID> 把消息目标钉到某台设备。
        if let id = ProcessInfo.processInfo.arguments
            .first(where: { $0.hasPrefix("-selectMessageDevice=") })?
            .dropFirst("-selectMessageDevice=".count) {
            selectedMessageDeviceID = String(id)
        }
        #endif
        // 联调：-sendMessage=<文字> 等价于在消息页敲一条发出去。
        if let text = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-sendMessage=") })?
            .dropFirst("-sendMessage=".count) {
            draft = String(text)
            sendDraft(String(text))
        }
        // 联调/演示：直接落到收件区看对端推进来的东西。
        if ProcessInfo.processInfo.arguments.contains("-openIncoming") {
            openUnassignedInbox()
        } else if let deviceID = launchDeviceArgument() {
            // 联调/演示：直接看某台设备发过来的东西。
            select(deviceID: deviceID)
        } else {
            selectDefaultFileIfNeeded()
        }
    }

    /// `-openDevice <deviceID>` 或 `-openFirstDevice`，只用于联调和截图。
    private func launchDeviceArgument() -> String? {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-openDevice"), index + 1 < args.count {
            return args[index + 1]
        }
        if args.contains("-openFirstDevice") {
            return library.remoteDevices.first(where: { !$0.isLocal })?.id
        }
        return nil
    }

    // MARK: - 选中态

    var filesInScope: [DropFile] {
        if selectedFolder == Self.timedFolderKey {
            return []
        }
        if let folder = selectedFolder, folder.hasPrefix(Self.incomingPrefix) {
            let id = String(folder.dropFirst(Self.incomingPrefix.count))
            return id.isEmpty ? library.unassignedIncoming : library.incomingFiles(from: id)
        }
        if selectedFolder == Self.unassignedIncomingKey {
            return library.unassignedIncoming
        }
        if let deviceID = scope.shareDeviceID {
            // Share 下面按设备看：已经投递的，加上已经加入这台设备、但还没送达的。
            // 后者落盘在 pendingTo 里，对端离线时显示「未发送」，上线后自动补发。
            let delivered = library.deliveredFiles(to: deviceID)
            let pendingPaths = Set(library.pendingDeliveries(to: deviceID))
            let pending = library.files.filter {
                $0.originDeviceID == nil && pendingPaths.contains($0.relativePath)
            }
            var seen = Set<String>()
            return (delivered + pending).filter { seen.insert($0.relativePath).inserted }
                .sorted { $0.modifiedAt > $1.modifiedAt }
        }
        if let deviceID = scope.deviceID {
            // 设备视角是「它发过来的」，不是「我这边的 Share」。
            // 方向别混：Share 永远是我发出去的，Accept 里分设备存的才是设备送来的。
            return library.incomingFiles(from: deviceID)
        }
        // 不再提供「全部 Share」这个总入口：Share 在 App 内部，只按在线设备看。
        return []
    }

    /// 这台设备视角下已经排队、但还没送达的 Share 文件数。
    func unsentShareCount(to deviceID: String) -> Int {
        let existing = Set(library.files.map(\.relativePath))
        return library.pendingDeliveries(to: deviceID).filter {
            existing.contains($0) && !library.isDelivered($0, to: deviceID)
        }.count
    }

    var selectedFile: DropFile? {
        if let id = selectedFileID, let match = filesInScope.first(where: { $0.id == id }) {
            return match
        }
        return filesInScope.first
    }

    func select(folder: String?) {
        selectedFolder = folder
        scope = .drop
        selectingIncoming = looksIncoming(folder)
        selectedFileID = filesInScope.first?.id
    }

    private func looksIncoming(_ folder: String?) -> Bool {
        guard let folder else { return false }
        return folder.hasPrefix(Self.incomingPrefix) || folder == Self.unassignedIncomingKey
    }

    func openUnassignedInbox() {
        route = .drop
        showingQueue = false
        boardTab = .accept
        select(folder: Self.unassignedIncomingKey)
        markDropRead()
    }

    func select(deviceID: String) {
        showingQueue = false
        boardTab = .accept
        UserDefaults.standard.set(deviceID, forKey: Self.lastTargetKey)
        selectedMessageDeviceID = deviceID
        scope = .device(deviceID)
        selectedFolder = nil
        // 设备视角看到的是 Accept 里那台送来的文件，检查器要按收件读。
        selectingIncoming = true
        selectedFileID = filesInScope.first?.id
        markDropRead()
        messages.markRead(from: deviceID)
    }

    func selectShareDevice(_ deviceID: String) {
        showingQueue = false
        boardTab = .deliver
        UserDefaults.standard.set(deviceID, forKey: Self.lastTargetKey)
        selectedMessageDeviceID = deviceID
        scope = .shareDevice(deviceID)
        selectedFolder = nil
        selectingIncoming = false
        selectedFileID = filesInScope.first?.id
    }

    func selectBoardTab(_ tab: DropBoardTab) {
        guard let id = currentDropDevice?.id ?? dropDevices.first?.id else { return }
        if tab == .accept {
            select(deviceID: id)
        } else {
            selectShareDevice(id)
            showingQueue = true
        }
    }

    /// 设备列表里点一台设备：直接落到它的收件箱（文本 + 文件混排）。
    func selectMessageDeviceInDrop(_ deviceID: String) {
        select(deviceID: deviceID)
        messages.markRead(from: deviceID)
    }

    /// 在线状态变化不改变用户选择，离线设备仍可排队。
    func selectInitialDropDeviceIfNeeded() {
        guard currentDropDevice == nil, selectedFolder == nil else { return }
        let preferred = UserDefaults.standard.string(forKey: Self.lastTargetKey)
        if let device = dropDevices.first(where: { $0.id == preferred })
            ?? dropDevices.first(where: \.isOnline) ?? dropDevices.first {
            if UserDefaults.standard.string(forKey: Self.lastBoardKey) == DropBoardTab.accept.rawValue {
                select(deviceID: device.id)
            } else {
                selectShareDevice(device.id)
            }
        }
    }

    private func selectDefaultFileIfNeeded() {
        if selectedFileID == nil || selectedFile == nil {
            selectedFileID = filesInScope.first?.id
        }
    }

    // MARK: - 动作

    func importViaPanel() {
        guard let deviceID = scope.shareDeviceID else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = DropL("投递给这台设备")
        guard panel.runModal() == .OK else { return }
        importDroppedFiles(panel.urls, to: deviceID)
    }

    /// 拖进 Share 设备视图的文件：先放进内部 Share，再定向投递给当前设备。
    func importDroppedFiles(_ urls: [URL], to deviceID: String) {
        guard !urls.isEmpty else { return }
        Task {
            await importAndPush(urls, to: deviceID)
        }
    }

    /// 相册选出来的图片：先落一份临时文件，再走和本地文件完全相同的导入链路。
    func importPhotoData(_ photos: [(name: String, data: Data)], to deviceID: String) {
        guard !photos.isEmpty else { return }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeoDropPhotos-\(UUID().uuidString)", isDirectory: true)
        var urls: [URL] = []
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for photo in photos {
                let url = directory.appendingPathComponent(photo.name)
                try photo.data.write(to: url, options: .atomic)
                urls.append(url)
            }
        } catch {
            toast = error.localizedDescription
            return
        }
        Task {
            await importAndPush(urls, to: deviceID)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func importAndPush(_ urls: [URL], to deviceID: String) async {
        let imported = await library.importFiles(urls)
        guard !imported.isEmpty else {
            toast = library.errorMessage ?? DropL("没能放进池子")
            return
        }

        // 导入成功就立刻挂进这台设备的列表，并标成传输中；
        // 真实字节进度随后由同步引擎一条条覆盖。
        pendingSharePaths[deviceID, default: []].formUnion(imported)
        library.enqueueDelivery(imported, to: deviceID)
        for path in imported {
            library.setTransferProgress(0, for: path)
        }
        selectedFileID = imported.first
        selectingIncoming = false
        await library.scan()

        await sync.pushFiles(imported, to: deviceID)
        let delivered = Set(library.deliveredFiles(to: deviceID).map(\.relativePath))
        pendingSharePaths[deviceID]?.subtract(delivered)
        if pendingSharePaths[deviceID]?.isEmpty == true {
            pendingSharePaths[deviceID] = nil
        }
        toast = sync.lastSummary
            ?? sync.errorMessage
            ?? DropL("已投递 %lld 个文件", imported.count)
    }

    /// 右键「再次投递」：不看清单，强制再发一次。
    func resend(_ file: DropFile) {
        guard let deviceID = scope.shareDeviceID else { return }
        pendingSharePaths[deviceID, default: []].insert(file.relativePath)
        library.enqueueDelivery([file.relativePath], to: deviceID)
        Task {
            await sync.pushFiles([file.relativePath], to: deviceID, force: true)
            let delivered = Set(library.deliveredFiles(to: deviceID).map(\.relativePath))
            pendingSharePaths[deviceID]?.subtract(delivered)
            toast = sync.lastSummary ?? sync.errorMessage ?? DropL("已再次投递")
        }
    }

    /// Accept 设备目录右键处理：删除目录和文件，或者只从列表移除。
    /// 两种情况都保留设备记录和配对关系。
    func hideDevice(_ device: DropDevice) {
        removeIncomingFolder(device, deleteFiles: false)
    }

    func deleteIncomingFolder(_ device: DropDevice) {
        let folder = library.incomingFolderName(for: device.id)
        let count = library.incomingFiles(from: device.id).count
        let alert = NSAlert()
        alert.messageText = DropL("处理 %@ 的接收目录？", device.displayName)
        alert.informativeText = DropL("删除目录会同时删掉本机 Accept/%@ 里的 %lld 个文件；仅从列表移除会保留这些文件，只是不再显示这台设备。设备记录和配对关系都会保留。", folder, count)
        // 默认按钮放安全选项，避免回车直接删文件。
        alert.addButton(withTitle: DropL("仅从列表移除"))
        alert.addButton(withTitle: DropL("删除目录及文件"))
        alert.addButton(withTitle: DropL("取消"))
        alert.alertStyle = .warning
        let choice = alert.runModal()
        guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
        removeIncomingFolder(device, deleteFiles: choice == .alertSecondButtonReturn)
    }

    private func removeIncomingFolder(_ device: DropDevice, deleteFiles: Bool) {
        let folder = library.incomingFolderName(for: device.id)
        do {
            try library.removeIncomingFolder(for: device.id, deleteFiles: deleteFiles)
            if currentDropDeviceID == device.id {
                scope = .drop
                selectedFolder = nil
                selectedFileID = nil
                showingQueue = false
                selectInitialDropDeviceIfNeeded()
            }
            toast = deleteFiles
                ? DropL("已删除接收目录 %@", folder)
                : DropL("已从列表移除 %@", folder)
        } catch {
            toast = error.localizedDescription
        }
    }

    /// 现在选中的文件在接收根里，删除/移出/显示都要走 Accept。
    var isIncomingScope: Bool {
        selectingIncoming
    }

    /// 收件的「在 Finder 中显示」：直接进入它所在的池子目录（Accept/<设备名>/）。
    func reveal(_ file: DropFile) {
        let url = isIncomingScope
            ? library.paths.acceptURL(forRelativePath: file.relativePath)
            : library.paths.url(forRelativePath: file.relativePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// 打开「给设备改名」弹窗，草稿先填当前显示名。
    func beginRenameDevice(_ device: DropDevice) {
        renameDeviceDraft = device.displayName
        renamingDeviceID = device.id
    }

    func commitRenameDevice() {
        guard let id = renamingDeviceID else { return }
        library.renameDevice(id: id, to: renameDeviceDraft)
        renamingDeviceID = nil
    }

    /// 改本机名字：广播的 TXT 和池子里的署名一起换，对端下次发现就用新名字。
    @discardableResult
    func renameLocalDevice(_ name: String) -> Bool {
        let before = library.localDevice.name
        library.renameLocalDevice(name)
        guard library.localDevice.name != before else { return false }
        sync.restartBroadcasting()
        toast = DropL("本机名称改成 %@", library.localDevice.name)
        return true
    }

    func revealRoot() {
        NSWorkspace.shared.open(library.paths.acceptRoot)
    }

    /// 头部那个「在 Finder 中显示」按当前视角走：收件（某台设备 / 来源不明）进
    /// `Accept/<设备名>/`，池子才进 Share 根。
    func revealScopeFolder() {
        guard scope.shareDeviceID == nil else { return }
        if let deviceID = scope.deviceID {
            let folder = library.incomingFolderName(for: deviceID)
            NSWorkspace.shared.open(library.paths.acceptRoot.appendingPathComponent(folder))
        } else if isIncomingScope || looksIncoming(selectedFolder) {
            NSWorkspace.shared.open(library.paths.acceptRoot)
        } else {
            NSWorkspace.shared.open(library.paths.root)
        }
    }

    func delete(_ file: DropFile) {
        do {
            try library.remove(file, fromIncoming: isIncomingScope)
            selectedFileID = filesInScope.first?.id
        } catch {
            toast = error.localizedDescription
        }
    }

    /// 单件删除也要二次确认：收件、Share 都走这里。
    func deleteConfirming(_ file: DropFile) {
        let alert = NSAlert()
        if isIncomingScope || file.originDeviceID != nil {
            alert.messageText = DropL("从收件区删除「%@」？", file.name)
            alert.informativeText = DropL("不可撤销。已经落在本机的这一份会直接消失。")
        } else {
            let holders = library.holderCount(for: file.relativePath, localHasFile: true)
            if holders <= 1 {
                alert.messageText = DropL("还没有任何设备取走这份文件")
                alert.informativeText = DropL("删掉之后池子里就没有这一份了，别的设备也取不到。要删吗？")
            } else {
                alert.messageText = DropL("删除「%@」？", file.name)
                alert.informativeText = DropL("不可撤销。已经取走的设备不受影响。")
            }
        }
        alert.addButton(withTitle: DropL("删除"))
        alert.addButton(withTitle: DropL("取消"))
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        delete(file)
    }

    /// 移出池子：选一个目录，真的搬走。
    func moveOut(_ file: DropFile) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = DropL("移到这里")
        panel.message = DropL("文件会被真的搬出池子，不是复制。")
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        do {
            try library.moveOut(file, to: directory, fromIncoming: isIncomingScope)
            toast = DropL("已移出到 %@", directory.lastPathComponent)
        } catch {
            toast = error.localizedDescription
        }
    }

    /// 发送端删本机原件时，若还没被任何设备取走，要拦一下。
    func deleteConfirmingPickup(_ file: DropFile) {
        let holders = library.holderCount(for: file.relativePath, localHasFile: true)
        if holders <= 1 {
            let alert = NSAlert()
            alert.messageText = DropL("还没有任何设备取走这份文件")
            alert.informativeText = DropL("删掉之后池子里就没有这一份了，别的设备也取不到。要删吗？")
            alert.addButton(withTitle: DropL("仍然删除"))
            alert.addButton(withTitle: DropL("取消"))
            alert.alertStyle = .warning
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        delete(file)
    }

    /// 第二栏的设备和第三栏的 Message 共用同一个当前设备。
    /// 置顶的设备不管在线离线都留在最上面，其余仍按在线优先、名字排序。
    var dropDevices: [DropDevice] {
        let devices = library.visibleTransferDevices
        let pinned = devices.filter { pinnedDeviceIDs.contains($0.id) }
        guard !pinned.isEmpty else { return devices }
        return pinned.sorted { left, right in
            if left.isOnline != right.isOnline { return left.isOnline }
            return left.displayName.localizedStandardCompare(right.displayName) == .orderedAscending
        } + devices.filter { !pinnedDeviceIDs.contains($0.id) }
    }

    func isPinned(_ deviceID: String) -> Bool {
        pinnedDeviceIDs.contains(deviceID)
    }

    func togglePin(_ deviceID: String) {
        if let index = pinnedDeviceIDs.firstIndex(of: deviceID) {
            pinnedDeviceIDs.remove(at: index)
        } else {
            pinnedDeviceIDs.append(deviceID)
        }
        UserDefaults.standard.set(pinnedDeviceIDs, forKey: Self.pinnedDevicesKey)
    }

    var currentDropDeviceID: String? {
        scope.shareDeviceID ?? scope.deviceID
    }

    var currentDropDevice: DropDevice? {
        guard let id = currentDropDeviceID else { return nil }
        return dropDevices.first { $0.id == id }
    }

    /// 消息页的设备一览：所有已配对远端设备，离线也保留，方便看排队消息。
    var messageDevices: [DropDevice] {
        library.prioritizedDevices.filter { !$0.isLocal }
    }

    var activeMessageDeviceID: String? {
        // 消息页里手动选过哪台就发哪台，这是明确意图。
        if let selectedMessageDeviceID,
           messageDevices.contains(where: { $0.id == selectedMessageDeviceID }) {
            return selectedMessageDeviceID
        }
        // 没手动选：池子里选中的设备在线就直接给它；
        // 它离线时改投一台在线的，否则消息会一直挂在离线设备上，看起来像发不出去。
        if let id = currentDropDeviceID,
           let device = messageDevices.first(where: { $0.id == id }) {
            if device.isOnline { return id }
            if let online = messageDevices.first(where: \.isOnline)?.id { return online }
            return id
        }
        return messageDevices.first(where: \.isOnline)?.id ?? messageDevices.first?.id
    }

    var activeMessageDevice: DropDevice? {
        guard let id = activeMessageDeviceID else { return nil }
        return messageDevices.first { $0.id == id }
    }

    func selectMessageDevice(_ device: DropDevice) {
        selectedMessageDeviceID = device.id
        messages.markRead(from: device.id)
    }

    /// 一条消息属于哪台设备：
    /// - 收到的：发送方 ID；
    /// - 我发的：待发或已送达里包含它。
    /// 旧版本可能把一条消息广播给多台，这时它会出现在每个目标设备的对话里。
    func threadMessages(for deviceID: String) -> [DropMessage] {
        messages.messages.filter { message in
            if message.isMine {
                if message.pendingDeviceIDs.contains(deviceID)
                    || message.deliveredDeviceIDs.contains(deviceID) {
                    return true
                }
                // 更早的版本没有记录目标：只有一台设备时才敢认领。
                return message.pendingDeviceIDs.isEmpty
                    && message.deliveredDeviceIDs.isEmpty
                    && messageDevices.count == 1
            }
            return message.senderDeviceID == deviceID
        }
    }

    func threadPendingCount(for deviceID: String) -> Int {
        messages.messages.filter {
            $0.isMine && $0.pendingDeviceIDs.contains(deviceID)
        }.count
    }

    func threadUnreadCount(for deviceID: String) -> Int {
        messages.unreadCount(from: deviceID)
    }

    /// 消息页的输入框是视图自己的本地状态，所以文字从外面传进来，别再读 `draft`。
    /// 现在只发给当前对话设备；离线消息留在 pending 里，回网补发。
    func sendDraft(_ text: String, to deviceID: String? = nil, allowArchive: Bool = true) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let target = deviceID ?? activeMessageDeviceID,
              messageDevices.contains(where: { $0.id == target }) else {
            toast = DropL("先在设备页配对一台设备")
            return
        }

        messages.send(trimmed, pendingDeviceIDs: [target])
        draft = ""

        if allowArchive, settings.value.autoArchiveMessages, let last = messages.messages.last {
            _ = try? messages.archive(last)
            Task { await library.scan() }
        }
        // 不等用户点同步：手一松就往外推。刚启动时对端可能还没登记地址，稍后再补一次。
        Task {
            await sync.flushMessages()
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await sync.flushMessages()
        }
    }

    func archive(_ message: DropMessage) {
        do {
            let relative = try messages.archive(message)
            library.markArchived(relative)
            toast = DropL("已归档到 %@", relative)
            Task { await library.scan() }
        } catch {
            toast = error.localizedDescription
        }
    }

    /// 消息页的「同步」按钮：和所有对端交换消息（先拉后推），不动文件清单。
    func syncAllMessages() async {
        await sync.syncMessagesNow()
        toast = DropL("已同步所有消息")
    }

    func syncNow() {
        Task {
            await sync.syncNow()
            if let summary = sync.lastSummary {
                toast = summary
            }
            if let error = sync.errorMessage {
                toast = error
            }
        }
    }

    func revealTimedDirectory() {
        NSWorkspace.shared.open(library.paths.timedDirectory)
    }

    // MARK: - 角标

    var messageBadge: Int {
        messages.incomingCount
    }

    var hasUnreadMessages: Bool {
        messages.incomingCount > 0
    }

    var awaitingCount: Int {
        library.awaitingPickupFiles.count
    }

}

// MARK: - 待发送列表

/// 一条排队中的待发送内容。文字和文件共用一张列表，顺序按加入时间。
struct DropOutboxItem: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case text
        case file
    }

    enum State: String, Codable {
        case waiting
        case sending
        case sent
        case failed
    }

    var id: String = UUID().uuidString
    var kind: Kind
    /// 文字内容；文件条目只留文件名。
    var text: String = ""
    var fileName: String = ""
    /// 文件在本地队列目录里的绝对路径。
    var storedPath: String = ""
    var byteCount: Int64 = 0
    var createdAt: Date = Date()
    var deviceID: String = ""
    var deviceName: String = ""
    var state: State = .waiting
    var progress: Double = 0
    var pairingRevoked: Bool?
    var errorText: String?

    var kindLabel: String {
        switch (kind, state) {
        case (.text, .waiting): return DropL("文本 · 待发")
        case (.text, .sending): return DropL("文本 · 发送中")
        case (.text, .sent): return DropL("文本 · 已送达")
        case (.text, .failed): return DropL("文本 · 发送失败")
        case (.file, .waiting): return DropL("文件 · 待发")
        case (.file, .sending): return DropL("文件 · 同步中")
        case (.file, .sent): return DropL("文件 · 已送达")
        case (.file, .failed): return DropL("文件 · 发送失败")
        }
    }

    // 建连和权限检查期间还没有发送文件内容。
    var showsProgress: Bool { state == .sending && kind == .file && progress > 0 }
    var showsRetry: Bool {
        state == .waiting || state == .failed || (state == .sending && kind == .file && !showsProgress)
    }

    var stateHint: String {
        if showsRetry { return DropL("待发送") }
        if state == .sent { return DropL("已送达") }
        return showsProgress ? "\(Int(progress * 100))%" : DropL("发送中")
    }
}

/// 待发送队列：先落盘再发送，设备离线也照收，上线后自动补发，发完即移出列表。
@MainActor
final class DropOutboxStore: ObservableObject {
    @Published private(set) var items: [DropOutboxItem] = []

    var onRevoked: (() -> Void)?
    private weak var sync: DropSyncEngine?
    private var activeSend: DropSendAttempt?
    private var offlineIDs = Set<String>()

    private var onlineIDs = Set<String>()

    func updateAvailability(_ devices: [DropDevice]) async {
        let online = Set(devices.filter(\.isOnline).map(\.id))
        let newlyOnline = online.subtracting(onlineIDs)
        onlineIDs = online
        offlineIDs = Set(items.map(\.deviceID)).subtracting(online)
        pendingOnlineIDs.formIntersection(online)
        if let activeSend, !online.contains(activeSend.deviceID) {
            activeSend.record(.offline)
            activeSend.cancel()
            resetProgress(activeSend.id)
        }
        // 心跳更新不应反复启动历史任务。
        if !newlyOnline.isEmpty {
            await flush(onlineDevices: devices.filter { newlyOnline.contains($0.id) })
        }
    }

    private func resetProgress(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id && $0.state == .sending }) else { return }
        items[index].state = .waiting
        items[index].progress = 0
        items[index].errorText = nil
        save()
    }

    private var flushing = false
    private var pendingOnlineIDs = Set<String>()
    private var purgeTasks: [String: Task<Void, Never>] = [:]
    private let storeURL: URL
    private let filesDirectory: URL

    init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LeoDrop", isDirectory: true)
        storeURL = base.appendingPathComponent("outbox.json")
        filesDirectory = base.appendingPathComponent("Outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        load()
    }

    func attach(sync: DropSyncEngine) {
        self.sync = sync
    }

    var waitingCount: Int {
        items.filter { $0.state == .waiting || $0.state == .sending || $0.state == .failed }.count
    }

    // MARK: 入队

    func enqueue(text: String, device: DropDevice) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        items.append(DropOutboxItem(kind: .text, text: trimmed, deviceID: device.id, deviceName: device.displayName))
        save()
        Task { await flush(onlineDevices: [device]) }
    }

    @discardableResult
    func enqueue(file url: URL, device: DropDevice) -> Bool {
        let id = UUID().uuidString
        let target = filesDirectory.appendingPathComponent(id + "-" + url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            return false
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0
        items.append(DropOutboxItem(
            kind: .file,
            fileName: url.lastPathComponent,
            storedPath: target.path,
            byteCount: size,
            deviceID: device.id,
            deviceName: device.displayName
        ))
        save()
        Task { await flush(onlineDevices: [device]) }
        return true
    }

    // MARK: 发送

    /// 把能发的都发掉：只动目标设备在线、且还没送达的条目。
    func flush(onlineDevices: [DropDevice]) async {
        guard let sync else { return }
        pendingOnlineIDs.formUnion(onlineDevices.filter(\.isOnline).map(\.id))
        guard !flushing else { return }
        flushing = true
        defer { flushing = false }

        // 已失败的条目由用户点击重试后再转回 waiting。
        while !pendingOnlineIDs.isEmpty {
            let targets = pendingOnlineIDs
            pendingOnlineIDs.removeAll()
            await sendPending(to: targets, sync: sync)
        }
    }

    private func sendPending(to targets: Set<String>, sync: DropSyncEngine) async {
        for snapshot in items where snapshot.state == .waiting {
            let deviceID = snapshot.deviceID
            guard targets.contains(deviceID), !offlineIDs.contains(deviceID),
                  let index = items.firstIndex(where: { $0.id == snapshot.id }) else { continue }
            items[index].state = .sending
            items[index].progress = 0
            items[index].errorText = nil

            let attempt = DropSendAttempt(id: snapshot.id, deviceID: deviceID)
            activeSend = attempt
            let failure = await DropSendAttempt.$current.withValue(attempt) {
                switch snapshot.kind {
                case .text:
                    return await sync.sendText(snapshot.text, to: deviceID)
                case .file:
                    let url = URL(fileURLWithPath: snapshot.storedPath)
                    return await sync.sendFile(at: url, to: deviceID) { [weak self] fraction in
                        Task { @MainActor in
                            guard self?.activeSend === attempt, !attempt.interrupted else { return }
                            self?.setProgress(snapshot.id, fraction)
                        }
                    }
                }
            }
            activeSend = nil
            // Offline, retry and removal already reset or remove the row.
            // A transport timeout also cancels the connection, but should
            // report its error and leave subsequent messages free to send.
            guard items.contains(where: { $0.id == snapshot.id && $0.state == .sending }) else { continue }
            attempt.record(failure == nil ? .sent : .failed)
            finish(snapshot.id, failure: failure)
        }
    }

    func retry(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        guard items[index].state != .sent else { return }
        if activeSend?.id == id {
            activeSend?.record(.retry)
            activeSend?.cancel()
        }
        items[index].progress = 0
        items[index].pairingRevoked = nil
        items[index].state = .waiting
        items[index].errorText = nil
        save()
    }

    func remove(_ id: String) {
        if activeSend?.id == id {
            activeSend?.record(.removed)
            activeSend?.cancel()
        }
        purgeTasks[id]?.cancel()
        purgeTasks[id] = nil
        if let item = items.first(where: { $0.id == id }), !item.storedPath.isEmpty {
            try? FileManager.default.removeItem(atPath: item.storedPath)
        }
        items.removeAll { $0.id == id }
        save()
    }

    func clearSent() {
        for item in items where item.state == .sent {
            remove(item.id)
        }
    }

    // MARK: 私有

    private func setProgress(_ id: String, _ fraction: Double) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].progress = min(0.99, max(0, fraction))
    }

    private func finish(_ id: String, failure: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if let failure {
            items[index].progress = 0
            items[index].state = .failed
            items[index].errorText = failure
            if failure == DropFileAccess.revoked.localizedDescription {
                items[index].pairingRevoked = true
                onRevoked?()
            }
            save()
            return
        }
        items[index].state = .sent
        items[index].progress = 1
        save()
        // 「发送完即清空」：留两秒让用户看到已送达，再连本地缓存一起删掉。
        let storedPath = items[index].storedPath
        purgeTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.purgeTasks[id] = nil
                self.items.removeAll { $0.id == id }
                if !storedPath.isEmpty {
                    try? FileManager.default.removeItem(atPath: storedPath)
                }
                self.save()
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([DropOutboxItem].self, from: data) else { return }
        items = decoded.filter {
            $0.kind == .text || FileManager.default.fileExists(atPath: $0.storedPath)
        }
        // 上次退出时正在发的条目，重启后回到待发。
        for index in items.indices where items[index].state != .sent {
            if items[index].state == .sending { items[index].state = .waiting }
            items[index].progress = 0
        }
        // 已送达的条目上次没来得及清：连本地缓存一起删，别留孤儿文件。
        for item in items where item.state == .sent {
            if !item.storedPath.isEmpty {
                try? FileManager.default.removeItem(atPath: item.storedPath)
            }
        }
        items.removeAll { $0.state == .sent }
        pruneOrphanFiles()
    }

    /// Outbox 目录里没有任何条目认领的文件（崩溃、强退留下的）直接清掉。
    private func pruneOrphanFiles() {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: filesDirectory.path) else { return }
        let known = Set(items.compactMap { item -> String? in
            guard !item.storedPath.isEmpty else { return nil }
            return URL(fileURLWithPath: item.storedPath).lastPathComponent
        })
        for name in names where !known.contains(name) {
            try? manager.removeItem(at: filesDirectory.appendingPathComponent(name))
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}
