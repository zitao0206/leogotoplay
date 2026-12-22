import SwiftUI
import AppKit

enum FolderSource {
    private static let key = "memo.source.bookmark"

    @MainActor static func choose() throws -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try bind(url)
        return url
    }

    private static func bind(_ url: URL) throws {
        let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: key)
    }

    static func restore() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale { try? withAccess(url) { try bind(url) } }
        return url
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    private static func withAccess<T>(_ url: URL, read: () throws -> T) rethrows -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try read()
    }

    static func files(in folder: URL) throws -> [URL] {
        try withAccess(folder) {
            let urls = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
            return urls.filter {
                guard ["txt", "md", "tsv"].contains($0.pathExtension.lowercased()),
                      let meta = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
                return meta.isRegularFile == true && meta.isSymbolicLink != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
    }

    static func read(_ file: URL, in folder: URL) throws -> String {
        try withAccess(folder) {
            guard file.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path ==
                    folder.resolvingSymlinksInPath().standardizedFileURL.path else { throw CocoaError(.fileReadNoPermission) }
            let input = try FileHandle(forReadingFrom: file)
            defer { try? input.close() }
            let maxBytes = 1_048_576
            guard let bytes = try input.read(upToCount: maxBytes + 1), bytes.count <= maxBytes,
                  let text = String(data: bytes, encoding: .utf8), !text.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return text
        }
    }
}

struct FolderBrowser: View {
    let folder: URL
    let select: (String) -> Void
    @State private var files: [URL] = []
    @State private var note = ""
    @State private var busy = true
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(folder.lastPathComponent)
            Text(T("选择一个 UTF-8 文本文件，最大 1 MB。仅保存确认添加的卡片。"))
                .font(.callout).foregroundStyle(.secondary)
            if busy { ProgressView().controlSize(.small) }
            if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
            List(files, id: \.self) { file in
                Button {
                    busy = true
                    Task {
                        do {
                            let content = try await Task.detached { try FolderSource.read(file, in: folder) }.value
                            select(content)
                        } catch { note = T("无法读取文件，请检查格式、大小和访问权限。") }
                        busy = false
                    }
                } label: {
                    Label(file.lastPathComponent, systemImage: "doc.text").frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle()).padding(.vertical, 5)
                }.buttonStyle(.plain).disabled(busy)
            }
        }.padding(24).frame(width: 520, height: 415)
        .dismissOnOutsideClick()
        .task {
            defer { busy = false }
            do {
                files = try await Task.detached { try FolderSource.files(in: folder) }.value
                if files.isEmpty { note = T("没有找到 TXT、MD 或 TSV 文件") }
            } catch { note = T("无法打开文件夹，请重新选择。") }
        }
    }
}
