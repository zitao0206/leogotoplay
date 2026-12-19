import AppKit
import LeogotoDropKit
import SwiftUI

/// 菜单栏弹层。这是主入口：随手写一句就发，不用先开窗口。
struct DropMenuBarView: View {
    @EnvironmentObject private var state: DropAppState
    @Environment(\.openWindow) private var openWindow
    @State private var draft = ""
    @State private var autoArchive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.4)
            composer
            Divider().opacity(0.4)
            recents
            Divider().opacity(0.4)
            footer
        }
        .frame(width: 330)
        .task { await state.start() }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text("所有设备").font(.system(size: 11))
            Spacer()
            Text(onlineText)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $draft)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .frame(height: 62)
                .padding(5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("输入或粘贴，回车发送…")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 10)
                            .padding(.top, 12)
                            .allowsHitTesting(false)
                    }
                }

            HStack(spacing: 8) {
                Toggle(isOn: $autoArchive) {
                    Text("同时归档成文件")
                        .font(.system(size: 10.5))
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)

                Spacer()

                Text("⌘↩ 发送")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 6) {
                Button {
                    state.importViaPanel()
                } label: {
                    Label("放文件", systemImage: "doc.badge.plus")
                        .font(.system(size: 11))
                }
                .controlSize(.small)

                Button {
                    openWindow(id: "compose")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("定时投递", systemImage: "clock")
                        .font(.system(size: 11))
                }
                .controlSize(.small)

                Spacer()

                Button {
                    send()
                } label: {
                    Text("发送")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("最近投递").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                Spacer()
                Button("全部") {
                    state.showMessageTab()
                    openMainWindow()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(DropTheme.accent)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)

            let recents = state.messages.messages.suffix(3).reversed()
            if recents.isEmpty {
                Text("还没有投递过东西")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            } else {
                ForEach(Array(recents)) { message in
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message.text, forType: .string)
                    } label: {
                        HStack(spacing: 6) {
                            Text(message.text)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer()
                            Text(DropFormat.clock(message.sentAt))
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("复制这条")
                }
            }
        }
        .padding(.bottom, 6)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Button {
                openMainWindow()
            } label: {
                HStack {
                    Label("打开主窗口", systemImage: "macwindow")
                        .font(.system(size: 11.5))
                    Spacer()
                    Text("⌘⇧L").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                state.syncNow()
            } label: {
                HStack {
                    Label(DropL(state.sync.phase.isBusy ? "正在同步…" : "同步所有来源"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11.5))
                    Spacer()
                    Text(state.sync.onlinePeerCount > 0 ? DropL("%lld 台在线", state.sync.onlinePeerCount) : DropL("没有设备在线"))
                        .font(.system(size: 10))
                        .foregroundStyle(state.sync.onlinePeerCount > 0 ? Color.secondary : DropTheme.warning)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state.sync.onlinePeerCount == 0 || state.sync.phase.isBusy)
        }
        .padding(.bottom, 4)
    }

    private var onlineText: String {
        let online = state.library.remoteDevices.filter(\.isOnline).count
        let offline = state.library.remoteDevices.filter { !$0.isLocal && !$0.isOnline }.count
        if offline > 0 { return DropL("%lld 台在线 · %lld 台离线待补", online, offline) }
        return DropL("%lld 台在线", online)
    }

    private func openMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func send() {
        let text = draft
        draft = ""
        if autoArchive {
            state.settings.value.autoArchiveMessages = true
        }
        state.draft = text
        state.sendDraft(text)
        if autoArchive {
            state.settings.value.autoArchiveMessages = false
        }
    }
}

/// 投递框：独立小窗，⌘⇧Space 或菜单栏唤起。
///
/// 投文字走消息流；投文件可以立刻入池，也可以定时揭示。
struct DropComposeView: View {
    @EnvironmentObject private var state: DropAppState
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var schedulesReveal = false
    @State private var revealAt = Date().addingTimeInterval(3_600)
    @State private var pendingFile: URL?
    @State private var targetFolder = "Medias"
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "paperplane.fill")
                    .foregroundStyle(DropTheme.accent)
                Text("投递")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(state.sync.onlinePeerCount > 0
                     ? DropL("%lld 台设备可见", state.sync.onlinePeerCount)
                     : DropL("没有设备在线，先存本地"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            TextEditor(text: $text)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .frame(height: 70)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("写一句，或粘贴一段…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 11)
                            .padding(.top, 13)
                            .allowsHitTesting(false)
                    }
                }

            Divider()

            HStack(spacing: 8) {
                Button {
                    pickFile()
                } label: {
                    Label(pendingFile?.lastPathComponent ?? DropL("选一个文件"), systemImage: "doc")
                        .font(.system(size: 11))
                        .lineLimit(1)
                }
                .controlSize(.small)

                Toggle(isOn: $schedulesReveal) {
                    Text("定时揭示").font(.system(size: 11))
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)

                Spacer()
            }

            if schedulesReveal {
                HStack(spacing: 8) {
                    DatePicker("", selection: $revealAt, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .controlSize(.small)
                    Text(DropL("按本机时区 %@", TimeZone.current.identifier))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Text("文件会先放进 .timed/，Finder 看不见；到点才 move 进池。关机错过则开机补做，不补发通知。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let error {
                Text(DropL(error))
                    .font(.system(size: 10.5))
                    .foregroundStyle(DropTheme.danger)
            }

            HStack {
                Text("文字只进消息流，不生成文件。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("取消") { dismiss() }
                    .controlSize(.small)
                Button("发送") { submit() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingFile == nil)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 440)
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = DropL("选这个文件")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pendingFile = url
    }

    private func submit() {
        error = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if let file = pendingFile, schedulesReveal {
            let relative = "\(targetFolder)/\(file.lastPathComponent)"
            do {
                try state.timed.seal(source: file, relativePath: relative, revealAt: revealAt)
                state.toast = DropL("已密封，将在 %@ 揭示", DropFormat.detailTime(revealAt))
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            return
        }

        if let file = pendingFile {
            Task {
                let imported = await state.library.importFiles([file])
                if imported.isEmpty {
                    self.error = state.library.errorMessage ?? DropL("没能放进池子")
                } else {
                    dismiss()
                }
            }
            return
        }

        if !trimmed.isEmpty {
            state.draft = trimmed
            state.sendDraft(trimmed)
            dismiss()
        }
    }
}
