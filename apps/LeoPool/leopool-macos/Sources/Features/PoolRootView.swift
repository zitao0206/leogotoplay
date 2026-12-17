import AppKit
import LeogotoPoolKit
import SwiftUI

/// 主窗口：可调宽的模块栏 + 内容。
struct PoolRootView: View {
    @EnvironmentObject private var state: PoolAppState
    @Environment(\.openWindow) private var openWindow
    /// 侧栏折叠态与会话一起留下，和 LeoCool 的侧栏开关一致。
    @AppStorage("pool.rail.collapsed") private var railCollapsed = false
    /// 栏宽也持久化：下次打开仍是用户拖出来的布局。
    @AppStorage("pool.rail.width") private var railWidth = Double(PoolTheme.railWidth + 4)
    @AppStorage("pool.tree.width") private var treeWidth = Double(PoolTheme.treeWidth)

    var body: some View {
        VStack(spacing: 0) {
            if state.folderAccess.needsAuthorization {
                PoolFolderGate()
            } else {
                HStack(spacing: 0) {
                    if !railCollapsed {
                        // LeoCool 的侧栏是一块浮起来的圆角面板，不贴窗口边。
                        PoolRail(collapsed: $railCollapsed, width: railWidth)
                            .padding(.leading, 6)
                            .padding(.trailing, 8)
                            .padding(.top, 6)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        PoolResizeHandle(width: $railWidth, range: 160...300)
                            .padding(.vertical, 14)
                    }
                    content
                        .background(PoolTheme.canvas)
                }
                .background(PoolTheme.windowBackdrop)
            }
        }
        .frame(minWidth: 1_150, minHeight: 680)
        .ignoresSafeArea(.container, edges: .top)
        .background(
            PoolTrafficLightInset(horizontal: 14, vertical: 9)
        )
        .navigationTitle(state.route.title)
        .task { await state.start() }
        .overlay(alignment: .topLeading) {
            // 收起后侧栏本身没了，按钮浮到红绿灯右侧，随时能再展开。
            if railCollapsed {
                PoolRailToggle(collapsed: $railCollapsed)
                    .padding(.leading, 72)
                    .padding(.top, -24)
            }
        }
        .overlay(alignment: .bottom) { toastView }
        .alert("给设备改名", isPresented: Binding(
            get: { state.renamingDeviceID != nil },
            set: { if !$0 { state.renamingDeviceID = nil } }
        )) {
            TextField("设备名称", text: $state.renameDeviceDraft)
            Button("取消", role: .cancel) { state.renamingDeviceID = nil }
            Button("保存") { state.commitRenameDevice() }
        } message: {
            Text("只在本机生效：列表里显示新名字，它发来的文件会落在 Accept/<新名字>/，对端自己改名也盖不掉。")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state.route {
        case .pool:
            HStack(spacing: 0) {
                PoolTreePane(width: treeWidth)
                    .padding(.top, 10)
                    .padding(.bottom, 10)
                PoolResizeHandle(width: $treeWidth, range: 150...340)
                    .padding(.vertical, 10)
                PoolWorkspacePane()
                    // 标题栏已让出：内容自己留出与红绿灯平齐的顶部留白。
                    .padding(.top, 30)
            }
            .background(PoolTheme.canvas)
        case .devices:
            PoolDevicesPane()
                .padding(.top, 30)
        case .settings:
            PoolSettingsView(embedded: true)
                .padding(.top, 30)
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast = state.toast {
            Text(toast)
                .font(.system(size: 12))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 18)
                .transition(.opacity)
                .task(id: toast) {
                    try? await Task.sleep(nanoseconds: 2_800_000_000)
                    state.toast = nil
                }
        }
    }
}

/// Pool 的第三栏：同一台设备，要么看文件，要么和它说话。
///
/// 顶部 `Deliver Files / Accept Files / Message` 同级切换；
/// 设备是谁由第二栏决定，这里不再选一次。
struct PoolWorkspacePane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(spacing: 0) {
            boardTabs

            Rectangle()
                .fill(PoolTheme.hairline)
                .frame(height: 1)

            switch state.boardTab {
            case .deliver, .accept:
                PoolFileListPane()
            case .message:
                PoolMessageThreadPane()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PoolTheme.canvas)
    }

    private var boardTabs: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(PoolBoardTab.allCases) { tab in
                    boardTabButton(tab)
                }
            }

            Spacer(minLength: 12)

            if let device = state.currentPoolDevice {
                HStack(spacing: 5) {
                    PoolDot(tone: device.isOnline ? .online : .offline, size: 6)
                    Text(device.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: 240, alignment: .trailing)
                .help(PoolL("文件与消息都只针对 %@。", device.displayName))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(PoolTheme.canvas)
    }

    private func boardTabButton(_ tab: PoolBoardTab) -> some View {
        let selected = state.boardTab == tab
        let unread = tab == .message ? state.hasUnreadMessages : false
        return Button {
            state.selectBoardTab(tab)
        } label: {
            HStack(spacing: 5) {
                Text(PoolBoardTabTitle(tab))
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                if unread {
                    Circle()
                        .fill(PoolTheme.danger)
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 6)
            .frame(height: 42)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(selected ? PoolTheme.accent : Color.clear)
                    .frame(height: 2)
                    .clipShape(Capsule())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText(for: tab))
    }

    private func helpText(for tab: PoolBoardTab) -> String {
        switch tab {
        case .deliver: return PoolL("看已经投递给这台设备的文件")
        case .accept: return PoolL("看这台设备发来的文件")
        case .message: return PoolL("只和这台设备对话")
        }
    }
}

/// 侧栏折叠开关：图标与 LeoCool 一致，无底色，悬停时显示提示。
struct PoolRailToggle: View {
    @Binding var collapsed: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { collapsed.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(PoolL(collapsed ? "展开侧栏" : "收起侧栏"))
    }
}

/// 可拖动的栏间分隔：1px 细线 + 7pt 透明命中区，悬停时换成左右拉伸光标。
private struct PoolResizeHandle: View {
    @Binding var width: Double
    let range: ClosedRange<Double>

    @State private var dragStartWidth: Double?
    @State private var hovering = false

    private var active: Bool { hovering || dragStartWidth != nil }

    var body: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(active ? PoolTheme.accent.opacity(0.75) : PoolTheme.hairline)
                .frame(width: active ? 1.5 : 1)
        }
        .frame(width: 7)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStartWidth == nil { dragStartWidth = width }
                    let start = dragStartWidth ?? width
                    width = min(max(start + value.translation.width, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in
                    dragStartWidth = nil
                    if hovering { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
                }
        )
        .accessibilityLabel(PoolL("拖动调整栏宽"))
        .help(PoolL("拖动调整栏宽"))
    }
}

/// 最左的模块栏，结构对齐 LeoCool：顶部应用名，下面是带图标和文字的整行入口。
struct PoolRail: View {
    @EnvironmentObject private var state: PoolAppState
    @Binding var collapsed: Bool
    var width: CGFloat = PoolTheme.railWidth + 4

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 与红绿灯同一行：右侧放折叠按钮，和 LeoCool 的侧栏开关同位置。
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                PoolRailToggle(collapsed: $collapsed)
            }
            .padding(.horizontal, 8)
            .padding(.top, 14)

            Text("LEOPOOL")
                .font(.system(size: 11, weight: .bold))
                .kerning(0.5)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 6)

            ForEach(PoolRoute.allCases) { route in
                railButton(route)
            }

            Spacer(minLength: 8)
        }
        .padding(.leading, 4)
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(PoolTheme.sidebarBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(PoolTheme.sidebarBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func railButton(_ route: PoolRoute) -> some View {
        let selected = state.route == route
        let showsBadge = route == .pool
            && (state.hasUnreadPoolFiles || state.hasUnreadMessages)
        return Button {
            state.open(route)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: route.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.primary : PoolTheme.accent)
                    .frame(width: 20)
                    .overlay(alignment: .topTrailing) {
                        if showsBadge {
                            Circle()
                                .fill(PoolTheme.danger)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(PoolTheme.sidebarBackground, lineWidth: 1.5))
                                .offset(x: 3, y: -3)
                        }
                    }
                Text(route.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected
                          ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
                          : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }
}

/// 沙盒下拿不到 `~/LeoPool/Share` 时的引导页。
struct PoolFolderGate: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(PoolTheme.accent)
            Text("先给池子一个目录")
                .font(.system(size: 17, weight: .semibold))
            Text(state.folderAccess.lastError ?? PoolL("需要一个可以被读写的位置来放池子。"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button(PoolL("选择目录…")) {
                state.folderAccess.chooseFolder()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text("选好之后需要重新打开一次窗口。Mac 上通常选 ~/LeoPool/Accept；Share 已收进 App 内部。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
