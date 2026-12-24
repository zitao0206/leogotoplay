import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LeogotoMemoKit
import LeoAgent

enum ModelMode: String, Identifiable {
    case builtIn, service, custom
    var id: Self { self }
}

struct ModelSettings: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    @State private var source: ModelMode = .builtIn
    @State private var file: GGUFReference?
    @State private var fileSize: Int64?
    @State private var endpoint = "http://127.0.0.1:11434/v1"
    @State private var modelID = ""
    @State private var models: [String] = []
    @State private var work: Task<Void, Never>?
    @State private var verified: MemoCoach?
    @State private var sample = ""
    @State private var removing = false
    @State private var draft = ModelProfile()
    @State private var providerName = ""
    @State private var key = ""
    @State private var status = ""
    @State private var showSavedConfigurations = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView { optionCard }
                .scrollIndicators(.hidden)
            footer
        }
        .frame(width: 640, height: 640)
        .background(MemoTheme.canvas)
        .dismissOnOutsideClick()
        .onAppear { hydrate() }
        .onDisappear { work?.cancel() }
        .onChange(of: endpoint) { _ in models = []; resetTest() }
        .onChange(of: modelID) { _ in resetTest() }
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
        VStack(spacing: 12) {
            optionCell(.builtIn, title: T("引用本地下载模型"), hint: nil) {
                builtInFields
            }
            optionCell(.service, title: T("本机服务"), hint: nil) {
                serviceFields
            }
            optionCell(.custom, title: T("配置模型"), hint: nil) {
                customFields
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 4)
    }

    private func optionCell(_ mode: ModelMode, title: String, hint: String?,
                            @ViewBuilder expanded: () -> some View) -> some View {
        let selected = source == mode
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: hint == nil ? 0 : 4) {
                    HStack(spacing: 6) {
                        Button { select(mode) } label: {
                            Text(title).font(.system(size: 13, weight: .semibold))
                        }.buttonStyle(.plain)
                        ModelSourceHelpButton(mode: mode)
                    }
                    if let hint {
                        Button { select(mode) } label: {
                            Text(hint)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        }.buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 10)
                Button { select(mode) } label: {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(selected ? MemoTheme.accent : Color.secondary.opacity(0.7))
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)
            expanded()
                .disabled(!selected)
                .opacity(selected ? 1 : 0.45)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? MemoTheme.accent.opacity(0.055) : MemoTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? MemoTheme.accent.opacity(0.9) : MemoTheme.line,
                              lineWidth: selected ? 1.2 : 1)
        )
    }

    private var builtInFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let file {
                HStack(spacing: 11) {
                    Image(systemName: "doc")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.url.lastPathComponent)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1).truncationMode(.middle)
                            .help(file.url.path)
                        if let fileSize {
                            Text("GGUF · " + ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Button(T("更换")) { pickLocalModel() }
                        .buttonStyle(ModelSecondaryButtonStyle())
                    Button(T("移除")) {
                        resetTest()
                        self.file = nil
                        fileSize = nil
                        removing = store.profile?.isFileModel == true
                    }
                    .buttonStyle(ModelSecondaryButtonStyle())
                }
                .padding(10)
                .background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Button(T("选择模型文件")) { pickLocalModel() }
                    .buttonStyle(ModelSecondaryButtonStyle())
            }
        }
    }

    private func pickLocalModel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = T("选择本地 GGUF 模型文件")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        resetTest()
        do {
            let selected = try GGUFReference.selected(url)
            let size = try selected.fileSize()
            file = selected
            fileSize = size
            removing = false
        } catch {
            status = store.modelError(error is GGUFError ? error : GGUFError.inaccessible)
        }
    }

    private var serviceFields: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                ForEach([("Ollama", 11434), ("LM Studio", 1234), ("MLX", 8080)], id: \.1) { name, port in
                    Button(name) {
                        endpoint = "http://127.0.0.1:\(port)/v1"
                        modelID = ""
                    }
                    .buttonStyle(ModelSecondaryButtonStyle())
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Base URL").foregroundStyle(.secondary)
                    TextField("http://127.0.0.1:11434/v1", text: $endpoint)
                    Button(T("搜索")) { discover() }
                        .buttonStyle(ModelSecondaryButtonStyle())
                }
                GridRow {
                    Text(T("模型名称")).foregroundStyle(.secondary)
                    TextField("qwen2.5:0.5b", text: $modelID)
                    Menu(T("选择")) {
                        ForEach(models, id: \.self) { model in
                            Button(model) { modelID = model }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .disabled(models.isEmpty).fixedSize()
                }
            }
            .font(.system(size: 11.5))
            .textFieldStyle(ModelTextFieldStyle())
        }
    }

    private func discover() {
        resetTest()
        models = []
        work = Task {
            defer { if !Task.isCancelled { work = nil } }
            do {
                let list = try await LocalChatService(endpoint).models()
                try Task.checkCancellation()
                models = list
                if list.isEmpty { status = T("未发现模型，请检查本机服务。") }
                else if !list.contains(modelID) { modelID = list[0] }
            } catch {
                if !Task.isCancelled { status = store.modelError(error) }
            }
        }
    }

    private var customFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 10) {
            if !store.cachedCloudProfiles.isEmpty {
                GridRow {
                    Text(T("历史配置")).foregroundStyle(.secondary)
                    Button { showSavedConfigurations.toggle() } label: {
                        Label(T("选择已保存配置"), systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MemoTheme.accent)
                    .fixedSize()
                    .popover(isPresented: $showSavedConfigurations, arrowEdge: .bottom) {
                        savedConfigurations
                    }
                }
            }
            GridRow {
                Text(T("服务商")).foregroundStyle(.secondary)
                TextField(T("如 OpenAI、DeepSeek、智谱"), text: $providerName)
            }
            GridRow {
                Text("Base URL").foregroundStyle(.secondary)
                TextField("https://api.example.com/v1", text: $draft.baseURL)
            }
            GridRow {
                Text(T("模型名称")).foregroundStyle(.secondary)
                TextField("gpt-4o-mini", text: $draft.model)
            }
            GridRow {
                Text("API Key").foregroundStyle(.secondary)
                SecureField(keyPlaceholder, text: $key)
            }
        }
        .font(.system(size: 11.5))
        .textFieldStyle(ModelTextFieldStyle())
    }

    private var savedConfigurations: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(store.cachedCloudProfiles.indices, id: \.self) { index in
                let saved = store.cachedCloudProfiles[index]
                HStack(spacing: 8) {
                    Button {
                        restore(saved)
                        showSavedConfigurations = false
                    } label: {
                        Text(configurationTitle(saved))
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(saved.baseURL)
                    Button {
                        if store.removeCachedCloudConfiguration(saved) {
                            if store.cachedCloudProfiles.isEmpty { showSavedConfigurations = false }
                        } else {
                            status = T("钥匙串操作失败")
                            showSavedConfigurations = false
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .accessibilityLabel(T("删除") + " " + configurationTitle(saved))
                    .help(T("删除此历史配置"))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
            }
        }
        .padding(6)
        .frame(width: 370)
        .memoPopoverPanel()
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            if !status.isEmpty {
                Text(status).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else if !sample.isEmpty {
                Label("Good morning! → " + sample, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green).lineLimit(3).textSelection(.enabled)
            }
            HStack(spacing: 10) {
                if !(source == .builtIn && removing) {
                    Button { test(saveOnSuccess: false) } label: {
                        Label(T("模型验证"), systemImage: "checkmark.shield")
                    }
                    .buttonStyle(ModelSecondaryButtonStyle(minHeight: 32))
                    .disabled(work != nil || (source == .builtIn && file == nil))
                }
                if work != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button(T("取消")) { work?.cancel(); dismiss() }
                    .buttonStyle(ModelSecondaryButtonStyle(minHeight: 32))
                    .keyboardShortcut(.cancelAction)
                Button(T("完成")) { finish() }
                    .primaryAction()
                    .keyboardShortcut(.defaultAction)
                    .disabled(work != nil)
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 20)
        .padding(.top, 8)
    }

    private func resetTest() {
        work?.cancel()
        work = nil
        sample = ""
        status = ""
        verified = nil
    }

    private func select(_ mode: ModelMode) {
        guard source != mode else { return }
        resetTest()
        source = mode
    }

    private func configurationTitle(_ profile: ModelProfile) -> String {
        let provider = profile.providerName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (provider?.isEmpty == false ? provider! : profile.provider.rawValue) + " · " + profile.model
    }

    private func restore(_ saved: ModelProfile) {
        resetTest()
        source = .custom
        draft = saved
        providerName = saved.providerName ?? ""
        key = store.cachedKey(for: saved) ?? ""
    }

    private var keyPlaceholder: String {
        store.profile?.baseURL == draft.baseURL || store.cachedCloudProfiles.contains(draft)
            ? T("已保存，留空保留") : T("Key 仅存本机")
    }

    private func hydrate() {
        // Local/service profiles must not hide the most recently saved cloud configuration.
        if let latest = store.cachedCloudProfiles.first {
            draft = latest
            providerName = latest.providerName ?? ""
        }
        guard let saved = store.profile else { return }
        if saved.isFileModel {
            source = .builtIn
            do {
                let reference = try saved.fileReference()
                file = reference
                let current = try reference.resolved()
                fileSize = try current.fileSize()
                file = current
            } catch {
                status = store.modelError(GGUFError.inaccessible)
            }
        } else if saved.localService == true {
            source = .service
            endpoint = saved.baseURL
            modelID = saved.model
        } else {
            source = .custom
            draft = saved
            providerName = saved.providerName ?? ""
        }
    }

    private func configuration() throws -> (ModelProfile, String) {
        switch source {
        case .builtIn:
            guard let file else { throw GGUFError.inaccessible }
            _ = try file.fileSize()
            return (ModelProfile(file: file), "")
        case .service:
            var service = ModelProfile(provider: .custom)
            service.localService = true
            service.model = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            service.baseURL = try LocalChatService(endpoint).baseURL.absoluteString
            return (service, "")
        case .custom:
            var custom = draft
            custom.provider = .custom
            let name = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.providerName = name.isEmpty ? nil : name
            custom.baseURL = custom.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.model = custom.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let secret = key.isEmpty ? store.cachedKey(for: custom) ?? store.storedKey(for: custom) ?? ""
                                     : key.trimmingCharacters(in: .whitespacesAndNewlines)
            return (custom, secret)
        }
    }

    private func test(saveOnSuccess: Bool) {
        resetTest()
        work = Task {
            defer { if !Task.isCancelled { work = nil } }
            do {
                let (profile, secret) = try configuration()
                let coach = try MemoCoach(agent: profile.client(key: secret))
                let result = try await coach.translate("Good morning!", to: "zh-Hans")
                try Task.checkCancellation()
                sample = result
                verified = coach
                if source == .custom { _ = store.cacheCloudConfiguration(profile, key: secret) }
                if saveOnSuccess { persist(profile, key: secret) }
            } catch {
                if !Task.isCancelled { status = store.modelError(error) }
            }
        }
    }

    private func persist(_ profile: ModelProfile, key: String) {
        if store.save(profile, key: key, testedCoach: verified) { dismiss() }
        else { status = T("钥匙串操作失败") }
    }

    private func finish() {
        guard work == nil else { return }
        if source == .builtIn && file == nil {
            if removing { store.disconnect(); dismiss() }
            else { status = T("请选择本地模型文件") }
            return
        }
        if source != .custom && verified == nil {
            test(saveOnSuccess: true)
            return
        }
        do {
            let (profile, secret) = try configuration()
            if source == .custom { _ = try profile.client(key: secret) }
            persist(profile, key: secret)
        } catch {
            status = store.modelError(error)
        }
    }

}

private struct ModelSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var minHeight: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(minHeight: minHeight)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.11 : 0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(MemoTheme.line, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
    }
}

private struct ModelTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(.system(size: 11.5))
            .textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(MemoTheme.line, lineWidth: 1)
            )
    }
}

private struct ModelSourceHelpButton: View {
    let mode: ModelMode
    @State private var showHelp = false

    var body: some View {
        Button { showHelp = true } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(T("查看说明"))
        .accessibilityLabel(T("查看说明"))
        .popover(isPresented: $showHelp, arrowEdge: .bottom) {
            ModelSourceHelp(mode: mode)
        }
    }
}

private struct ModelSourceHelp: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    let mode: ModelMode
    private let siteURL = "https://modelscope.cn/"

    private var title: String {
        switch mode {
        case .builtIn: return T("引用本地下载模型")
        case .service: return T("本机服务")
        case .custom: return T("配置模型")
        }
    }

    private var message: String {
        switch mode {
        case .builtIn:
            return T("选择已下载到本机的 GGUF 模型文件，由应用内置引擎直接加载。无需 API Key，内容不会上传；模型需与 llama.cpp 兼容。")
        case .service:
            return T("连接本机已运行的 Ollama、LM Studio 或 MLX 等模型服务。请先启动服务并下载模型，再填写 Base URL（到 /v1）和模型名称。无需云端 API Key。")
        case .custom:
            return T("支持 OpenAI、DeepSeek 等云端 API，自行填写服务商、Base URL、模型名称和 API Key。Key 仅保存在本机钥匙串；原文会发送给服务商，可能产生费用。")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)

            if mode == .builtIn {
                Divider()
                VStack(alignment: .leading, spacing: 16) {
                    helpSection(title: T("支持的模型格式")) {
                        bulletText(T("GGUF：llama.cpp 系主流量化格式，提供 Q4_K_M、Q5_K_M、Q8_0 等量化档位；推荐选择 K_M 均衡档，兼顾体积与质量。"))
                        bulletText(T("SafeTensors、MLX、ONNX 和 Core ML 模型需由兼容的本机服务加载，再连接其 OpenAI 兼容接口。"))
                    }
                    helpSection(title: T("推荐开源模型")) {
                        bulletText(T("轻量双语可选 Qwen2.5-0.5B-Instruct（Q4_K_M 约 0.49GB）、Qwen3-0.6B 等，适合单词释义与短句翻译。"))
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(T("开源模型下载参考地址："))
                            Text(siteURL).foregroundStyle(MemoTheme.accent)
                        }
                    }
                }
            }

            HStack {
                if copied {
                    Text(T("网址已复制到剪贴板"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if mode == .builtIn {
                    Button(T("复制网站")) { copySite() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                }
                Button(T("确认")) { dismiss() }
                    .primaryAction()
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(width: mode == .builtIn ? 440 : 340, alignment: .leading)
        .background(MemoTheme.canvas)
    }

    private func helpSection<Content: View>(title: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .medium))
            VStack(alignment: .leading, spacing: 6) { content() }
        }
    }

    private func bulletText(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("·")
            Text(text)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func copySite() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(siteURL, forType: .string)
        copied = true
    }
}
