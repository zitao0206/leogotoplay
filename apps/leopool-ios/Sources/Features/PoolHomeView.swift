import SwiftUI
import UniformTypeIdentifiers
import LeogotoPoolKit

struct PoolHomeView: View {
    @StateObject private var store = PoolStore()
    @State private var isImporterPresented = false
    @State private var activeAlert: ActiveAlert?

    private enum ActiveAlert: Identifiable {
        case importFailed(String)
        case delete(PoolItem)

        var id: String {
            switch self {
            case .importFailed: return "import-failed"
            case .delete(let item): return "delete-\(item.id.uuidString)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    summaryCard
                }

                if store.items.isEmpty {
                    Section {
                        emptyState
                    }
                } else {
                    Section {
                        ForEach(store.items) { item in
                            row(item)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        activeAlert = .delete(item)
                                    } label: {
                                        Label("pool.delete", systemImage: "trash")
                                    }
                                }
                                .contextMenu {
                                    ShareLink(item: store.url(for: item)) {
                                        Label("pool.share", systemImage: "square.and.arrow.up")
                                    }
                                    Button(role: .destructive) {
                                        activeAlert = .delete(item)
                                    } label: {
                                        Label("pool.delete", systemImage: "trash")
                                    }
                                }
                        }
                    } header: {
                        Text("pool.storage.title")
                    }
                }

                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "lock.shield")
                            .foregroundStyle(.secondary)
                        Text("pool.footer")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("pool.title")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        isImporterPresented = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("pool.import"))
                }
            }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    do {
                        try store.addFiles(urls)
                    } catch {
                        activeAlert = .importFailed(error.localizedDescription)
                    }
                case .failure(let error):
                    activeAlert = .importFailed(error.localizedDescription)
                }
            }
            .alert(item: $activeAlert) { alert in
                switch alert {
                case .importFailed(let detail):
                    return Alert(
                        title: Text("pool.import.failed.title"),
                        message: Text(detail),
                        dismissButton: .cancel(Text("pool.cancel"))
                    )
                case .delete(let item):
                    return Alert(
                        title: Text("pool.delete.title"),
                        message: Text("pool.delete.message"),
                        primaryButton: .destructive(Text("pool.remove")) {
                            store.delete(item)
                        },
                        secondaryButton: .cancel(Text("pool.cancel"))
                    )
                }
            }
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.72)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "drop.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text("pool.subtitle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text("pool.totalLabel")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(verbatim: "\(store.items.count) · \(sizeText(store.totalByteCount))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)
        }
        .padding(.vertical, 6)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.10))
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 74, height: 74)

            VStack(spacing: 6) {
                Text("pool.empty.title")
                    .font(.headline)
                Text("pool.empty.message")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                isImporterPresented = true
            } label: {
                Label("pool.import", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }

    private func row(_ item: PoolItem) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.accentColor.opacity(0.10))
                Image(systemName: item.kind.systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.body)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    kindLabel(item.kind)
                    Text(verbatim: "·")
                    Text(verbatim: sizeText(item.byteCount))
                    Text(verbatim: "·")
                    Text(verbatim: DateText.ymd(item.addedAt))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
        }
        .padding(.vertical, 3)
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
}
