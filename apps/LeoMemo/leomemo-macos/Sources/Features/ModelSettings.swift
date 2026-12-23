import SwiftUI
import LeogotoMemoKit
import LeoAgent

enum ModelMode: String, Identifiable {
    case builtIn, custom
    var id: Self { self }
}

struct ModelSettings: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    @State private var source: ModelMode = .builtIn
    @State private var localPath: String?
    @State private var draft = ModelProfile()
    @State private var providerName = ""
    @State private var key = ""
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            optionCard
            Spacer(minLength: 16)
            footer
        }
        .frame(width: 460)
        .background(MemoTheme.canvas)
        .dismissOnOutsideClick()
        .onAppear { hydrate() }
        .dialogAllowsAppTermination()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(T("选择模型"))
                .font(.system(size: 17, weight: .semibold))
            Text(T("选择 AI 提示与翻译所用的模型配置。"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .padding(.bottom, 16)
    }

    private var optionCard: some View {
        VStack(spacing: 0) {
            optionCell(.custom, title: T("配置模型"),
                       hint: T("自备 API Key，自定义服务商、地址与模型。")) {
                customFields
            }
            Divider().padding(.leading, 14)
            optionCell(.builtIn, title: T("引用本地下载模型"),
                       hint: T("引用本机已下载的本地模型，无需 API Key。")) {
                builtInFields
            }
        }
        .background(MemoTheme.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(MemoTheme.line, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 22)
    }

    private func optionCell(_ mode: ModelMode, title: String, hint: String,
                            @ViewBuilder expanded: () -> some View) -> some View {
        VStack(spacing: 0) {
            Button { select(mode) } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 13, weight: .medium))
                        Text(hint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 10)
                    Image(systemName: source == mode ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(source == mode ? MemoTheme.accent : Color.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if source == mode {
                expanded()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
    }

    private var builtInFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 14) {
                GridRow {
                    Text(T("模型文件"))
                    if let path = localPath {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .lineLimit(1)
                            if let size = localFileSize {
                                Text(size)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 12) {
                                Button(T("更换")) { pickLocalModel() }
                                Button(T("移除")) { localPath = nil }
                            }
                        }
                    } else {
                        Button(T("选择模型文件")) { pickLocalModel() }
                    }
                }
            }
            Text(T("本地运行，无需 API Key。"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var localFileSize: String? {
        guard let path = localPath,
              let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return nil }
        return ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
    }

    private func pickLocalModel() {
        let panel = NSOpenPanel()
        panel.allowedFileTypes = ["gguf"]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.message = T("选择本地 GGUF 模型文件")
        if panel.runModal() == .OK, let url = panel.url {
            localPath = url.path
        }
    }

    private var customFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 14) {
            GridRow {
                Text(T("服务商"))
                TextField(T("如 OpenAI、DeepSeek、智谱"), text: $providerName)
            }
            GridRow { Text("Base URL"); TextField("https://api.example.com/v1", text: $draft.baseURL) }
            GridRow { Text(T("模型名称")); TextField("gpt-4o-mini", text: $draft.model) }
            GridRow { Text("API Key"); SecureField(keyPlaceholder, text: $key) }
        }.textFieldStyle(.roundedBorder)
    }

    private var footer: some View {
        HStack {
            if !status.isEmpty {
                Text(status).foregroundStyle(MemoTheme.accent)
            }
            Spacer()
            Button(T("完成")) { finish() }
                .primaryAction()
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 20)
        .padding(.top, 16)
    }

    private func select(_ mode: ModelMode) {
        source = mode
    }

    private var keyPlaceholder: String {
        store.profile?.baseURL == draft.baseURL ? T("已保存，留空保留") : T("Key 仅存本机")
    }

    private func hydrate() {
        if let saved = store.profile {
            draft = saved
            providerName = saved.providerName ?? ""
            if saved.builtIn == true {
                source = .builtIn
                localPath = saved.localFilePath
            } else {
                source = .custom
            }
        } else {
            source = .builtIn
        }
    }

    private func finish() {
        let profile: ModelProfile
        if source == .builtIn {
            guard let path = localPath, !path.isEmpty else {
                status = T("请选择本地模型文件")
                return
            }
            var local = ModelProfile(provider: .custom, localFilePath: path, builtIn: true)
            local.model = URL(fileURLWithPath: path).lastPathComponent
            profile = local
        } else {
            var custom = draft
            custom.provider = .custom
            let trimmed = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.providerName = trimmed.isEmpty ? nil : trimmed
            profile = custom
        }
        let secret: String
        if source == .builtIn {
            secret = ""
        } else {
            secret = key.isEmpty
                ? (store.storedKey(for: profile) ?? "")
                : key.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if store.save(profile, key: secret) {
            dismiss()
        } else {
            status = T("钥匙串操作失败")
        }
    }
}
