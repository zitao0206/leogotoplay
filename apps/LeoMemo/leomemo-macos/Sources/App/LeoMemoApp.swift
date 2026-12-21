import SwiftUI
import LeoUI
import LeoCore
import LeogotoMemoKit

@main
struct LeoMemoApp: App {
    @StateObject private var store = MemoStore()
    @ObservedObject private var language = memoLanguage

    var body: some Scene {
        Window("LeoMemo", id: "main") {
            MemoRoot()
                .id(language.currentCode)
                .environmentObject(store)
                .environment(\.locale, language.locale)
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
                Button { store.showModel = true } label: {
                    Label(store.profile == nil ? T("云端 Key · 未配置") : T("云端 Key · 已配置"),
                          systemImage: store.profile == nil ? "key" : "checkmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }.buttonStyle(.plain).padding(14)
            }
        } detail: {
            switch store.section {
            case .review: ReviewPage()
            case .library: LibraryPage()
            case .strategy: StrategyPage()
            case .settings: SettingsPage()
            }
        }
        .sheet(isPresented: $store.showModel) { ModelSettings() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in store.today = Date() }
        .onChange(of: scenePhase) { if $0 == .active { store.today = Date() } }
        .alert(store.message ?? "", isPresented: Binding(get: { store.message != nil },
                                                       set: { if !$0 { store.message = nil } })) {
            Button(T("关闭"), role: .cancel) {}
        }
    }
}
