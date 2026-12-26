import AppKit
import SwiftUI
import LeogotoMemoKit

struct ArticleReader: View {
    @EnvironmentObject private var store: MemoStore
    let card: MemoCard
    let dismiss: () -> Void
    @State private var selected: MemoCard?
    @State private var notes: [ReadingNote]?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(card.paragraphTitle ?? T("阅读"), systemImage: "book")
                    .font(.title2.bold()).lineLimit(1)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 28, height: 28)
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help(T("关闭"))
            }.padding(18)
            Divider()
            if let notes {
                ScrollView {
                    ReadingColumns(text: card.front, notes: notes, cards: store.library.cards) {
                        selected = $0
                    }.frame(maxWidth: .infinity)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MemoTheme.canvas)
        .task {
            let input = card.readingNotes ?? "", text = card.front
            notes = await Task.detached { ReadingNote.match(input, in: text) }.value
        }
        .sheet(item: $selected) { CardEditor(card: $0, defaultBook: nil).allowsAppTermination() }
    }
}

private struct ReadingColumns: NSViewRepresentable {
    let text: String
    let notes: [ReadingNote]
    let cards: [MemoCard]
    let open: (MemoCard) -> Void

    func makeNSView(context: Context) -> ReadingPage {
        ReadingPage(text: text, notes: notes)
    }

    func updateNSView(_ view: ReadingPage, context: Context) {
        view.open = open
        view.words = Dictionary(cards.lazy.filter { $0.kind == .word }.map {
            ($0.front.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), $0)
        }, uniquingKeysWith: { first, _ in first })
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ReadingPage, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.arrange(width))
    }
}

// Measure and draw with the same TextKit layout so notes follow line wraps and Unicode offsets.
private final class ReadingPage: NSView {
    override var isFlipped: Bool { true }
    private var bodyText: NSTextView!
    private let sidebar = NSView()
    private let notes: [ReadingNote]
    private var labels: [NSTextField] = []
    private var measuredWidth: CGFloat = -1
    private var measuredHeight: CGFloat = 0
    var open: ((MemoCard) -> Void)?
    var words: [String: MemoCard] = [:] {
        didSet {
            for (index, note) in notes.enumerated() {
                let linked = words[note.word] != nil
                labels[index].textColor = linked ? NSColor(MemoTheme.linkAccent) : .secondaryLabelColor
                let prefix = note.range == nil ? T("未匹配") + " · " : "•  "
                labels[index].stringValue = prefix + note.text + (linked ? " ↗" : "")
            }
            measuredWidth = -1
            needsLayout = true
        }
    }

    init(text: String, notes: [ReadingNote]) {
        self.notes = notes
        super.init(frame: .zero)
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = NSColor(MemoTheme.surface).cgColor
        addSubview(sidebar)
        let highlights = notes.compactMap { note -> (NSRange, NSColor)? in
            guard let range = note.range else { return nil }
            return (range, NSColor(MemoTheme.accent).withAlphaComponent(0.26))
        }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 8
        style.paragraphSpacing = 8
        let content = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ])
        let storage = NSTextStorage(attributedString: content)
        let manager = HighlightLayoutManager()
        manager.highlights = highlights
        let container = NSTextContainer()
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        bodyText = NSTextView(frame: .zero, textContainer: container)
        bodyText.isEditable = false
        bodyText.drawsBackground = false
        bodyText.textContainerInset = .zero
        bodyText.textContainer?.lineFragmentPadding = 0
        bodyText.textContainer?.widthTracksTextView = false
        for (index, note) in notes.enumerated() {
            let label = NSTextField(wrappingLabelWithString: "")
            label.font = .systemFont(ofSize: 15)
            label.tag = index
            label.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(showCard(_:))))
            labels.append(label)
            addSubview(label)
        }
        addSubview(bodyText)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func showCard(_ gesture: NSClickGestureRecognizer) {
        guard let index = gesture.view?.tag, let card = words[notes[index].word] else { return }
        open?(card)
    }

    override func layout() {
        super.layout()
        _ = arrange(bounds.width)
    }

    func arrange(_ width: CGFloat) -> CGFloat {
        guard width != measuredWidth, let container = bodyText.textContainer,
              let manager = bodyText.layoutManager else { return measuredHeight }
        measuredWidth = width
        let side: CGFloat = notes.isEmpty ? 0 : min(220, max(144, width * 0.2))
        let main = max(1, width - side - 52)
        container.containerSize = CGSize(width: main, height: CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let height = ceil(manager.usedRect(for: container).height) + 8
        bodyText.frame = CGRect(x: 26, y: 24, width: main, height: height)
        var next: CGFloat = 24
        for (index, note) in notes.enumerated() {
            let label = labels[index]
            if let range = note.range {
                let glyph = manager.glyphIndexForCharacter(at: range.location)
                next = max(next, 26 + manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY)
            } else {
                next = max(next, height + 40)
            }
            let size = label.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: side - 32, height: 100000))
            label.frame = CGRect(x: width - side + 16, y: next, width: side - 32, height: ceil(size.height) + 4)
            next = label.frame.maxY + 16
        }
        measuredHeight = max(height + 48, next + 12)
        sidebar.frame = CGRect(x: width - side, y: 0, width: side, height: measuredHeight)
        return measuredHeight
    }
}

// Rounded pill backgrounds behind matched words, kept vertically centered on the glyphs.
private final class HighlightLayoutManager: NSLayoutManager {
    var highlights: [(range: NSRange, color: NSColor)] = []

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let container = textContainers.first else { return }
        let vPad: CGFloat = 3
        let hPad: CGFloat = 3
        for (range, color) in highlights where NSIntersectionRange(range, glyphsToShow).length > 0 {
            var rect = boundingRect(forGlyphRange: range, in: container)
            rect.origin.x += origin.x
            rect.origin.y += origin.y
            rect = rect.insetBy(dx: -hPad, dy: -vPad)
            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            color.setFill()
            path.fill()
        }
    }
}
