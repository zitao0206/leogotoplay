import SwiftUI
import UserNotifications
import LeoUI
import LeoCore
import LeogotoMemoKit

extension View {
    /// Let the app quit even when this sheet or dialog presentation is open.
    /// SwiftUI sheets otherwise block termination by default (macOS 15.4+
    /// exposes the opt-out; older systems have no presentation to unblock).
    @ViewBuilder
    func allowsAppTermination() -> some View {
        if #available(macOS 15.4, *) {
            self.presentationPreventsAppTermination(false)
        } else {
            self
        }
    }

    @ViewBuilder
    func dialogAllowsAppTermination() -> some View {
        if #available(macOS 15.4, *) {
            self.dialogPreventsAppTermination(false)
        } else {
            self
        }
    }
}

/// Ends attached modal sheets / panels before termination so the app can quit
/// cleanly while a secondary page or sheet (e.g. the review session) is open.
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    private let notificationDelegate = AppNotificationDelegate()

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = notificationDelegate
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for window in sender.windows {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
        }
        if let modalWindow = sender.modalWindow {
            sender.stopModal()
            modalWindow.orderOut(nil)
        }
        return .terminateNow
    }
}

/// Shows review reminders as banners even while LeoMemo is in the foreground.
final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

@main
struct LeoMemoApp: App {
    @StateObject private var store = MemoStore()
    @ObservedObject private var language = memoLanguage
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var lifecycleDelegate

    var body: some Scene {
        Window("LeoMemo", id: "main") {
            MemoRoot()
                .id(language.currentCode)
                .environmentObject(store)
                .interfaceLanguage(language.locale)
                .frame(minWidth: 890, minHeight: 610)
                .preferredColorScheme(.dark)
                .tint(MemoTheme.accent)
                .background(MacMainWindowChrome(backgroundColor: NSColor(MemoTheme.canvas)))
        }
        .defaultSize(width: 1180, height: 700)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(T("我的")) { store.section = .settings }.keyboardShortcut(",")
            }
            CommandMenu(T("学习")) {
                ForEach(Array(SectionID.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.title) { store.section = section }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }
    }
}

private struct MemoRoot: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        MacMainSplitView("LeoMemo", canvas: MemoTheme.canvas) {
            VStack(alignment: .leading, spacing: 4) {
                Text(T("学习")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.leading, 15).padding(.bottom, 4)
                ForEach(SectionID.allCases) { section in
                    MacSidebarButton(section.title, systemImage: section.icon, selected: store.section == section,
                                     accent: MemoTheme.accent) { store.section = section }
                    .overlay(alignment: .trailing) {
                        if section == .review && !store.queue.due.isEmpty {
                            Text("\(store.queue.due.count)").font(.caption.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(MemoTheme.accent.opacity(0.16), in: Capsule())
                                .foregroundStyle(MemoTheme.accent).padding(.trailing, 14).allowsHitTesting(false)
                        }
                    }
                }
                Spacer()
            }
        } detail: {
            switch store.section {
            case .review: ReviewPage()
            case .library: LibraryPage()
            case .strategy: StrategyPage()
            case .settings: SettingsPage()
            }
        }
        .sheet(isPresented: $store.showModel) { ModelSettings().allowsAppTermination() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in store.today = Date() }
        .onChange(of: scenePhase) { if $0 == .active { store.today = Date() } }
        .alert(store.message ?? "", isPresented: Binding(get: { store.message != nil },
                                                       set: { if !$0 { store.message = nil } })) {
            Button(T("关闭"), role: .cancel) {}
        }
    }
}
