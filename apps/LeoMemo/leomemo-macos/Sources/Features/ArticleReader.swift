import AppKit
import SwiftUI
import LeogotoMemoKit

struct ArticleReader: View {
    let card: MemoCard
    let dismiss: () -> Void
    @State private var notes: [ReadingNote]?
    @Environment(\.displayScale) private var displayScale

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
                    ReadingColumns(text: card.front, notes: notes)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 60 / displayScale)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MemoTheme.canvas)
        .task {
            let input = card.readingNotes ?? "", text = card.front
            notes = await Task.detached { ReadingNote.annotations(input, in: text) }.value
        }
    }
}

private struct ReadingColumns: NSViewRepresentable {
    let text: String
    let notes: [ReadingNote]

    func makeNSView(context: Context) -> ReadingPage {
        ReadingPage(text: text, notes: notes)
    }

    func updateNSView(_ view: ReadingPage, context: Context) {}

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
    private var selectedNote: Int?
    private var mouseMonitor: Any?
    private var measuredWidth: CGFloat = -1
    private var measuredHeight: CGFloat = 0

    init(text: String, notes: [ReadingNote]) {
        self.notes = notes
        super.init(frame: .zero)
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = NSColor(MemoTheme.surface).cgColor
        addSubview(sidebar)
        let highlightColor = NSColor(MemoTheme.accent).withAlphaComponent(0.26)
        let highlights = Set(notes.flatMap(\.ranges)).map { ($0, highlightColor) }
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
        for note in notes {
            let prefix = note.range == nil ? T("未匹配") + " · " : ""
            let label = NSTextField(wrappingLabelWithString: prefix + note.text)
            label.font = .systemFont(ofSize: 15)
            label.textColor = .secondaryLabelColor
            labels.append(label)
            addSubview(label)
        }
        addSubview(bodyText)
    }

    required init?(coder: NSCoder) { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        guard newWindow != nil else { return }
        // Observe without consuming clicks, preserving native text selection and copying.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            self.selectNote(event.clickCount == 2 ? self.noteIndex(at: event.locationInWindow) : nil)
            return event
        }
    }

    private func noteIndex(at location: NSPoint) -> Int? {
        let point = bodyText.convert(location, from: nil)
        guard bodyText.visibleRect.contains(point), let manager = bodyText.layoutManager,
              let container = bodyText.textContainer else { return nil }
        let origin = bodyText.textContainerOrigin
        let position = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = manager.glyphIndex(for: position, in: container)
        guard glyph < manager.numberOfGlyphs,
              manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1),
                                   in: container).contains(position) else { return nil }
        let character = manager.characterIndexForGlyph(at: glyph)
        return notes.firstIndex { note in
            note.ranges.contains { NSLocationInRange(character, $0) }
        }
    }

    private func selectNote(_ index: Int?) {
        guard index != selectedNote else { return }
        if let previous = selectedNote {
            labels[previous].stringValue = notes[previous].text
        }
        selectedNote = index
        guard let index else { return }
        let note = notes[index]
        let value = NSMutableAttributedString(attributedString: labels[index].attributedStringValue)
        let word = (note.text as NSString).range(of: note.word, options: [.anchored, .caseInsensitive])
        guard word.location != NSNotFound else { return }
        value.addAttributes([.backgroundColor: NSColor.selectedTextBackgroundColor,
                             .foregroundColor: NSColor.selectedTextColor], range: word)
        labels[index].attributedStringValue = value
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
            next = label.frame.maxY + 8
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
        guard let container = textContainers.first, let storage = textStorage else { return }
        let visible = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        for (range, color) in highlights where NSIntersectionRange(range, visible).length > 0 {
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { continue }
            enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineRange, _ in
                let part = NSIntersectionRange(glyphs, lineRange)
                guard part.length > 0 else { return }
                let bounds = self.boundingRect(forGlyphRange: part, in: container)
                // Center on the type, excluding the extra spacing below each line.
                let baseline = line.minY + self.location(forGlyphAt: part.location).y
                let height = (bounds.height + 4) * 2 / 3
                let rect = NSRect(x: origin.x + bounds.minX - 3,
                                  y: origin.y + baseline - (font.capHeight + height) / 2,
                                  width: bounds.width + 6, height: height)
                color.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            }
        }
    }
}
