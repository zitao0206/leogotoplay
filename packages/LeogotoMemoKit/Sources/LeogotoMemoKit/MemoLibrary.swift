import Foundation

public struct Notebook: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var note: String
    public var sampleTitle: Bool?

    public init(title: String, note: String = "") {
        self.id = UUID()
        self.title = title
        self.note = note
    }
}

public enum Recall: String, Codable, Sendable, CaseIterable {
    case missed, unsure, known
}

public struct MemoCard: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case word, sentence, paragraph
        public static func infer(_ text: String) -> Kind {
            if text.contains("\n") || text.count > 120 { return .paragraph }
            return text.split(whereSeparator: \.isWhitespace).count > 4 ||
                text.contains(where: { ".?!。！？".contains($0) }) ? .sentence : .word
        }
    }

    public let id: UUID
    public var bookID: UUID
    public var front: String
    public var back: String
    public var kind: Kind
    public var memo: String?
    public internal(set) var started: Date?
    var cycleStart: Date?
    public internal(set) var due: Date?
    public internal(set) var lastReview: Date?
    public internal(set) var recall: Recall?
    public internal(set) var step: Int = 0
    public internal(set) var mastered: Bool = false

    public init(bookID: UUID, front: String, back: String = "", kind: Kind? = nil) {
        id = UUID()
        self.bookID = bookID
        self.front = front
        self.back = back
        self.kind = kind ?? .infer(front)
    }
}

public struct StudyPlan: Codable, Equatable, Sendable {
    public enum Preset: String, Codable, CaseIterable, Sendable {
        case standard, sprint, weekly, custom

        public var days: [Int] {
            switch self {
            case .standard, .custom: return [1, 2, 4, 7, 15, 30]
            case .sprint: return [1, 2, 3, 5, 7]
            case .weekly: return [2, 4, 7]
            }
        }
    }

    public var preset: Preset = .standard
    public var customDays = Preset.standard.days
    public var days: [Int] { preset == .custom ? customDays : preset.days }
    public var newLimit = 10
    public var reviewLimit = 50
    public var archiveMastered = true

    public init() {}

    public mutating func setDays(_ values: [Int]) {
        let days = Set(values.filter { (1...3650).contains($0) }).sorted()
        guard !days.isEmpty else { return }
        customDays = days
        preset = .custom
    }
}

public struct StudyQueue: Sendable {
    public let due: [MemoCard]
    public let fresh: [MemoCard]
    public let reviewed: Int
    public let learned: Int
    public var cards: [MemoCard] { due + fresh }
    public var progress: Double {
        let total = reviewed + due.count
        return total == 0 ? 0 : Double(reviewed) / Double(total)
    }
}

public struct MemoLibrary: Codable, Equatable, Sendable {
    public var books: [Notebook]
    public var cards: [MemoCard]
    public var plan = StudyPlan()

    public init(books: [Notebook] = [], cards: [MemoCard] = []) {
        self.books = books
        self.cards = cards
    }

    public func queue(at now: Date = Date(), calendar: Calendar = .current) -> StudyQueue {
        func today(_ value: Date?) -> Bool {
            value.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        }
        let start = calendar.startOfDay(for: now)
        let learned = cards.filter { today($0.started) }.count
        let reviewed = cards.filter { today($0.lastReview) && !today($0.started) }.count
        let pending = cards.filter {
            !$0.mastered && !today($0.lastReview) &&
            ($0.due.map { calendar.startOfDay(for: $0) <= start } ?? false)
        }.sorted { ($0.due ?? now) < ($1.due ?? now) }
        let new = cards.lazy.filter { !$0.mastered && $0.started == nil }
        return StudyQueue(due: Array(pending.prefix(max(0, plan.reviewLimit - reviewed))),
                          fresh: Array(new.prefix(max(0, plan.newLimit - learned))),
                          reviewed: reviewed, learned: learned)
    }

    /// Days are milestones from the first study day. Late reviews never trigger catch-up on the same day.
    @discardableResult
    public mutating func grade(_ id: UUID, _ result: Recall, at date: Date = Date(),
                               calendar: Calendar = .current) -> Bool {
        guard let i = cards.firstIndex(where: { $0.id == id }),
              queue(at: date, calendar: calendar).cards.contains(where: { $0.id == id }) else { return false }
        var card = cards[i]
        let today = calendar.startOfDay(for: date)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let isNew = card.started == nil
        if isNew { card.started = today }
        let anchor = card.cycleStart ?? card.started ?? today
        card.lastReview = date
        card.recall = result
        let days = plan.days
        switch result {
        case .missed:
            card.cycleStart = today
            card.step = 0
            card.due = tomorrow
        case .unsure:
            card.due = tomorrow
        case .known:
            if !isNew { card.step += 1 }
            if card.step >= days.count {
                card.mastered = true
                card.due = nil
            } else {
                let target = calendar.date(byAdding: .day, value: days[card.step], to: anchor) ?? tomorrow
                card.due = max(tomorrow, target)
            }
        }
        cards[i] = card
        return true
    }

    public mutating func restart(_ id: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[i].started = nil
        cards[i].cycleStart = nil
        cards[i].lastReview = nil
        cards[i].due = nil
        cards[i].step = 0
        cards[i].recall = nil
        cards[i].mastered = false
    }

    /// 直接把条目标记为已掌握（不经过复习评分），用于详情页手动归档。
    public mutating func markMastered(_ id: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        var card = cards[i]
        card.mastered = true
        card.due = nil
        card.recall = .known
        card.step = plan.days.count
        if card.lastReview == nil { card.lastReview = Date() }
        cards[i] = card
    }

    public func visibleCards(in bookID: UUID?) -> [MemoCard] {
        cards.filter { card in
            guard let bookID else { return card.mastered }
            return card.bookID == bookID && !(card.mastered && plan.archiveMastered)
        }
    }

    public mutating func deleteBook(_ id: UUID) {
        books.removeAll { $0.id == id }
        cards.removeAll { $0.bookID == id }
    }

    /// A plain paragraph stays intact. TSV lines can carry individual translations.
    public mutating func addText(_ text: String, to bookID: UUID) {
        guard books.contains(where: { $0.id == bookID }) else { return }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = normalized.components(separatedBy: normalized.contains("\t") ? "\n" : "\n\n")
        for part in parts {
            let fields = part.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let front = fields.first, !front.isEmpty else { continue }
            cards.append(MemoCard(bookID: bookID, front: front, back: fields.count == 2 ? fields[1] : ""))
        }
    }
}
