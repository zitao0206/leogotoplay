import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPoolKit

struct PoolMacView: View {
    @ObservedObject var store: PoolStore
    @State private var selection = Set<PoolItem.ID>()
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if store.items.isEmpty {
                emptyState
            } else {
                itemList
            }

            Divider()
            footer
        }
        .frame(minWidth: 760, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDeleteCommand(perform: deleteSelection)
        .alert(
            "pool.import.failed.title",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("pool.cancel", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "drop.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 4) {
                Text("pool.title")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                Text("pool.subtitle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 20)

            VStack(alignment: .trailing, spacing: 3) {
                Text("pool.totalLabel")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text(verbatim: "\(store.items.count) · \(sizeText(store.totalByteCount))")
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Button(action: presentImporter) {
                Label("pool.import", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
    }

    private var itemList: some View {
        List(selection: $selection) {
            ForEach(store.items) { item in
                row(item)
                    .tag(item.id)
                    .contextMenu {
                        ShareLink(item: store.url(for: item)) {
                            Label("pool.share", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([store.url(for: item)])
                        } label: {
                            Label("pool.showInFinder", systemImage: "folder")
                        }
                        Divider()
                        Button(role: .destructive) {
                            store.delete(item)
                            selection.remove(item.id)
                        } label: {
                            Label("pool.delete", systemImage: "trash")
                        }
                    }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.10))
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 88, height: 88)

            Text("pool.empty.title")
                .font(.title3.weight(.semibold))
            Text("pool.empty.message")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            Button(action: presentImporter) {
                Label("pool.import", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
            Text("pool.footer")
            Spacer()
            Text(verbatim: "\(store.items.count) · \(sizeText(store.totalByteCount))")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private func row(_ item: PoolItem) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.10))
                Image(systemName: item.kind.systemImage)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.body)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    kindLabel(item.kind)
                    Text(verbatim: "·")
                    Text(verbatim: DateText.ymd(item.addedAt))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Text(verbatim: sizeText(item.byteCount))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            NSWorkspace.shared.activateFileViewerSelecting([store.url(for: item)])
        }
    }

    private func kindLabel(_ kind: PoolItem.Kind) -> Text {
        switch kind {
        case .video: return Text("kind.video")
        case .audio: return Text("kind.audio")
        case .image: return Text("kind.image")
        case .document: return Text("kind.document")
        case .other: return Text("kind.other")
        }
    }

    private func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func presentImporter() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.item]
        guard panel.runModal() == .OK else { return }
        do {
            try store.addFiles(panel.urls)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteSelection() {
        let targets = store.items.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }
        for item in targets {
            store.delete(item)
        }
        selection.removeAll()
    }
}
