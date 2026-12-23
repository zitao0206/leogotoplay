#if os(macOS)
import Foundation
import Metal
import llama

public enum GGUFError: Error, Equatable {
    case inaccessible, unsupported, contextLimit, generationFailed
}

/// Carries the macOS sandbox grant, not the contents of a model. Old profiles
/// without a grant can still be used if the original file is readable.
public struct GGUFReference: Sendable {
    public let url: URL
    public let bookmark: Data?

    public init(url: URL, bookmark: Data? = nil) {
        self.url = url
        self.bookmark = bookmark
    }

    public static func selected(_ url: URL) throws -> Self {
        let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                         includingResourceValuesForKeys: nil, relativeTo: nil)
        return Self(url: url, bookmark: data)
    }

    public func resolved() throws -> Self {
        guard let bookmark else { return self }
        var stale = false
        guard let current = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                     relativeTo: nil, bookmarkDataIsStale: &stale) else {
            throw GGUFError.inaccessible
        }
        if stale {
            let access = current.startAccessingSecurityScopedResource()
            defer { if access { current.stopAccessingSecurityScopedResource() } }
            return try Self.selected(current)
        }
        return Self(url: current, bookmark: bookmark)
    }

    public func fileSize() throws -> Int64 {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try Self.validate(url)
    }

    static func validate(_ file: URL) throws -> Int64 {
        guard file.isFileURL, file.pathExtension.lowercased() == "gguf" else { throw GGUFError.unsupported }
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize,
              let handle = try? FileHandle(forReadingFrom: file) else { throw GGUFError.inaccessible }
        defer { try? handle.close() }
        guard size > 24, let header = try handle.read(upToCount: 8),
              header == Data([71, 71, 85, 70, 3, 0, 0, 0]) ||
              header == Data([71, 71, 85, 70, 2, 0, 0, 0]) else { throw GGUFError.unsupported }
        return Int64(size)
    }
}

/// One actor per selected model. Reuse the memory-mapped weights, never the
/// conversation or KV cache. The native decode loop runs off the UI actor.
public actor GGUFAgent: TextAgent {
    private static let backend: Void = {
        // The default logger prints file paths, model metadata and the entire compute graph.
        llama_log_set({ level, message, _ in
            if level == GGML_LOG_LEVEL_ERROR, let message { fputs(message, stderr) }
        }, nil)
        llama_backend_init()
    }()
    private let reference: GGUFReference
    private var weights: Weights?
    private var idle: Task<Void, Never>?

    public init(reference: GGUFReference) { self.reference = reference }

    private func unloadIfIdle() {
        guard !Task.isCancelled else { return }
        weights = nil
    }

    public func reply(instruction: String, input: String) async throws -> String {
        try Task.checkCancellation()
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgentError.invalidReply }
        idle?.cancel()
        defer {
            idle = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                await self?.unloadIfIdle()
            }
        }
        if weights == nil {
            _ = Self.backend
            weights = try Weights(url: reference.resolved().url)
        }
        guard let weights else { throw GGUFError.inaccessible }
        return try weights.generate(instruction: instruction, input: input)
    }
}

private final class Weights {
    let url: URL
    let scoped: Bool
    let model: OpaquePointer
    let vocab: OpaquePointer

    init(url: URL) throws {
        self.url = url
        let access = url.startAccessingSecurityScopedResource()
        scoped = access
        do {
            _ = try GGUFReference.validate(url)
            var params = llama_model_default_params()
            params.progress_callback = { _, _ in !Task.isCancelled }
            #if arch(x86_64)
            let cpuOnly = true
            #else
            let cpuOnly = MTLCreateSystemDefaultDevice() == nil
            #endif
            // Zero GPU layers alone still initializes the default (Metal) device.
            // Pass an empty, null-terminated device list for a genuinely CPU-only run.
            var noDevice: OpaquePointer?
            let handle = withUnsafeMutablePointer(to: &noDevice) { devices in
                if cpuOnly {
                    params.devices = devices
                    params.n_gpu_layers = 0
                }
                return llama_model_load_from_file(url.path, params)
            }
            guard let loaded = handle else {
                try Task.checkCancellation()
                throw GGUFError.unsupported
            }
            guard let tokens = llama_model_get_vocab(loaded),
                  llama_model_has_decoder(loaded), !llama_model_has_encoder(loaded),
                  llama_model_chat_template(loaded, nil) != nil else {
                llama_model_free(loaded)
                throw GGUFError.unsupported
            }
            model = loaded
            vocab = tokens
        } catch {
            if access { url.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    deinit {
        llama_model_free(model)
        if scoped { url.stopAccessingSecurityScopedResource() }
    }

    private func prompt(_ instruction: String, _ input: String, capacity: Int) throws -> [llama_token] {
        let template = llama_model_chat_template(model, nil)
        guard instruction.utf8.count + input.utf8.count < 131072 else { throw GGUFError.contextLimit }
        var utf8 = [CChar](repeating: 0, count: 4096 + 2 * (instruction.utf8.count + input.utf8.count))
        let count = "system".withCString { system in
            "user".withCString { user in
                instruction.withCString { first in
                    input.withCString { second in
                        let chat = [llama_chat_message(role: system, content: first),
                                    llama_chat_message(role: user, content: second)]
                        return llama_chat_apply_template(template, chat, chat.count, true, &utf8, Int32(utf8.count))
                    }
                }
            }
        }
        guard count > 0, count <= utf8.count else { throw GGUFError.unsupported }
        var tokens = [llama_token](repeating: 0, count: capacity)
        let n = llama_tokenize(vocab, utf8, count, &tokens, Int32(capacity), true, true)
        guard n > 0, n <= capacity - 16 else { throw GGUFError.contextLimit }
        return Array(tokens.prefix(Int(n)))
    }

    func generate(instruction: String, input: String) throws -> String {
        let capacity = min(4096, Int(llama_model_n_ctx_train(model)))
        guard capacity > 32 else { throw GGUFError.unsupported }
        let tokens = try prompt(instruction, input, capacity: capacity)
        try Task.checkCancellation()

        var params = llama_context_default_params()
        let limit = min(512, capacity - tokens.count)
        params.n_ctx = UInt32(tokens.count + limit)
        params.n_batch = 256
        params.n_ubatch = 256
        params.n_threads = Int32(min(6, max(1, ProcessInfo.processInfo.activeProcessorCount / 2)))
        params.n_threads_batch = params.n_threads
        guard let context = llama_init_from_model(model, params) else { throw GGUFError.generationFailed }
        defer { llama_free(context) }
        guard let batch = llama_batch_ext_init(context) else { throw GGUFError.generationFailed }
        defer { llama_batch_ext_free(batch) }
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            throw GGUFError.generationFailed
        }
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(sampler, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.08, 0, 0))
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())

        var position: llama_pos = 0
        func decode(_ ids: ArraySlice<llama_token>) throws {
            try Task.checkCancellation()
            llama_batch_ext_clear(batch)
            for idx in ids.indices {
                let row = llama_batch_ext_add_token(batch, 0, ids[idx])
                guard row >= 0, llama_batch_ext_set_pos(batch, row, &position),
                      llama_batch_ext_set_output_logits(batch, row, idx == ids.endIndex - 1) else {
                    throw GGUFError.generationFailed
                }
                position += 1
            }
            guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else {
                throw GGUFError.generationFailed
            }
        }

        let step = Int(llama_n_batch(context))
        for start in stride(from: 0, to: tokens.count, by: step) {
            try decode(tokens[start..<min(start + step, tokens.count)])
        }
        var output = [llama_token]()
        for _ in 0..<limit {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            output.append(token)
            try decode(output.suffix(1))
        }
        guard !output.isEmpty else { throw AgentError.invalidReply }
        var bytes = [CChar](repeating: 0, count: 65536)
        let count = llama_detokenize(vocab, output, Int32(output.count), &bytes, Int32(bytes.count), true, false)
        guard count > 0 else { throw AgentError.invalidReply }
        let reply = String(decoding: bytes.prefix(Int(count)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { throw AgentError.invalidReply }
        return reply
    }
}
#endif
