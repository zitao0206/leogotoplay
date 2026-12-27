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

public enum StudyMode: String, Codable, Sendable {
    case daily, free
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
    public var paragraphTitle: String?
    public var memo: String?
    public var readingNotes: String?
    /// Per-card review intervals (excluding D0). Nil falls back to the global plan.
    public var customDays: [Int]?

    public var title: String {
        if kind == .paragraph, let title = paragraphTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty { return title }
        return String(front.prefix(while: { !$0.isNewline }))
    }
    public internal(set) var started: Date?
    var cycleStart: Date?
    public internal(set) var due: Date?
    public internal(set) var lastReview: Date?
    // Older libraries only had scheduled reviews.
    public internal(set) var lastMode: StudyMode?
    public internal(set) var recall: Recall?
    public internal(set) var step: Int = 0
    public internal(set) var mastered: Bool = false

    /// Only the fields changed by an explicit move need a backup. Older decks
    /// and cards that completed the whole schedule have no suspended progress.
    private struct SuspendedProgress: Codable, Equatable, Sendable {
        let day: Int
        let due: Date?
        let recall: Recall?
    }
    private var suspended: SuspendedProgress?

    public init(bookID: UUID, front: String, back: String = "", kind: Kind? = nil) {
        id = UUID()
        self.bookID = bookID
        self.front = front
        self.back = back
        self.kind = kind ?? .infer(front)
    }

    /// Mastery has the same completed D30 track even on a shorter or custom plan.
    public static let masteredStages = [0] + StudyPlan.Preset.standard.days

    public func effectiveDays(in plan: StudyPlan) -> [Int] {
        guard let custom = customDays, !custom.isEmpty else { return plan.days }
        return custom
    }

    public func effectiveStageDays(in plan: StudyPlan) -> [Int] {
        [0] + effectiveDays(in: plan)
    }

    /// Replace the per-card custom intervals. Valid 1...3650 days are deduped
    /// and sorted; an empty result falls back to the global plan (nil).
    public mutating func setCustomDays(_ values: [Int]) {
        let days = Set(values.filter { (1...3650).contains($0) }).sorted()
        customDays = days.isEmpty ? nil : days
    }

    public func stageDay(in plan: StudyPlan) -> Int? {
        if mastered { return Self.masteredStages.last }
        guard let index = stageIndex(in: plan) else { return nil }
        return effectiveStageDays(in: plan)[index]
    }

    /// Index into `plan.stageDays`; nil when mastered or still a brand-new word.
    public func stageIndex(in plan: StudyPlan) -> Int? {
        guard !mastered else { return nil }
        guard started != nil else { return nil }
        return min(step, effectiveStageDays(in: plan).count - 1)
    }

    /// True once the card has been studied at least once (D0 or later).
    public var isLearned: Bool { started != nil && !mastered }

    /// A nil destination is the fixed Mastered collection. Keep the original
    /// notebook ID as provenance, so the same notebook can also be selected again.
    public mutating func move(to destination: UUID?, plan: StudyPlan, calendar: Calendar = .current) {
        guard let destination else {
            guard suspended == nil else { return }
            suspended = SuspendedProgress(day: stageDay(in: plan) ?? 0, due: due, recall: recall)
            mastered = true
            step = effectiveDays(in: plan).count
            due = nil
            recall = .known
            return
        }
        bookID = destination
        guard mastered else { return }
        mastered = false
        let days = effectiveDays(in: plan)
        if let suspended {
            // A changed plan can place the same day at a different index.
            step = days.prefix { $0 <= suspended.day }.count
            due = suspended.due
            recall = suspended.recall
            self.suspended = nil
        }
        guard let started, !days.isEmpty else {
            resetToNew()
            return
        }
        // For graduates and legacy archives, reopen the last recoverable
        // interval. An overdue date must retain its priority in the daily queue.
        step = max(0, min(step, days.count - 1))
        if due == nil {
            due = calendar.date(byAdding: .day, value: days[step], to: cycleStart ?? started)
        }
    }

    fileprivate func isVisible(in bookID: UUID, plan: StudyPlan) -> Bool {
        // The automatic archive preference must not undo an explicit move.
        self.bookID == bookID && (!mastered || (!plan.archiveMastered && suspended == nil))
    }

    /// Move the card back to a brand-new word, clearing every study trace.
    public mutating func resetToNew() {
        suspended = nil
        started = nil
        cycleStart = nil
        lastReview = nil
        lastMode = nil
        recall = nil
        step = 0
        due = nil
        mastered = false
    }

    /// Move the card to a stage index into `plan.stageDays`.
    /// Index 0 = D0: learned once, pending the review cycle.
    public mutating func applyStage(_ stageIndex: Int, plan: StudyPlan,
                                   at date: Date = Date(), calendar: Calendar = .current) {
        guard !mastered else { return }
        let stages = effectiveStageDays(in: plan)
        let days = effectiveDays(in: plan)
        let k = max(0, min(stageIndex, stages.count - 1))
        if k >= days.count {
            move(to: nil, plan: plan)
            return
        }
        let today = calendar.startOfDay(for: date)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        if k == 0 {
            // D0: learned once, not yet in the review cycle.
            if started == nil { started = today }
            cycleStart = today
            step = 0
            due = tomorrow
            lastReview = nil
            lastMode = nil
            recall = nil
        } else {
            if started == nil { started = today }
            if cycleStart == nil { cycleStart = today }
            step = k
            let anchor = cycleStart ?? started ?? today
            let target = calendar.date(byAdding: .day, value: days[step], to: anchor) ?? tomorrow
            due = max(tomorrow, target)
        }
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
    // The index is also the number of completed intervals. Do not insert a
    // synthetic D1 into weekly or custom schedules that start on another day.
    public var stageDays: [Int] { [0] + days }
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
    public enum PracticeFilter: Sendable {
        case mixed, newItems, learnedItems
    }

    public let due: [MemoCard]
    public let fresh: [MemoCard]
    let reviewedCards: [MemoCard]
    let learnedCards: [MemoCard]
    public var reviewed: Int { reviewedCards.count }
    public var learned: Int { learnedCards.count }
    public var completedCards: [MemoCard] {
        (reviewedCards + learnedCards).sorted { ($0.lastReview ?? .distantPast) > ($1.lastReview ?? .distantPast) }
    }
    public let practiced: Int
    public let freeCards: [MemoCard]
    public var cards: [MemoCard] { due + fresh }
    public var isComplete: Bool { due.isEmpty && fresh.isEmpty }
    public var progress: Double {
        let done = reviewed + learned
        let total = done + due.count + fresh.count
        return total == 0 ? 1 : Double(done) / Double(total)
    }

    public func freeRound(_ filter: PracticeFilter = .mixed) -> [MemoCard] {
        freeCards.filter { filter.includes($0) }.shuffled().interleavedByBook()
    }
}

private extension StudyQueue.PracticeFilter {
    func includes(_ card: MemoCard) -> Bool {
        switch self {
        case .mixed: return true
        case .newItems: return card.started == nil
        case .learnedItems: return card.started != nil
        }
    }
}

/// Use the same notebook order when the home page refreshes and when a rating is saved.
private struct DailyShuffle: RandomNumberGenerator {
    var seed: UInt64

    mutating func next() -> UInt64 {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return seed
    }
}

private extension Array where Element == MemoCard {
    /// Input is already in due-date or import order. Count completed slots so a rating
    /// in any order cannot displace a different card from today's capped selection.
    func dailySelection(limit: Int, completed: [MemoCard], bookOrder: [UUID: Int]) -> [MemoCard] {
        guard limit > completed.count, !isEmpty else { return [] }
        let remaining = limit - completed.count
        guard bookOrder.count > 1 else { return Array<MemoCard>(prefix(remaining)) }

        var positions = completed.reduce(into: [UUID: Int]()) { $0[$1.bookID, default: 0] += 1 }
        let ranked = map { card in
            let position = positions[card.bookID, default: 0]
            positions[card.bookID] = position + 1
            return (card: card, position: position, book: bookOrder[card.bookID] ?? Int.max)
        }
        return ranked.sorted { lhs, rhs in
            if let a = lhs.card.due, let b = rhs.card.due, a != b { return a < b }
            if lhs.position != rhs.position { return lhs.position < rhs.position }
            return lhs.book < rhs.book
        }.prefix(remaining).map(\.card)
    }

    /// Preserve the order within each notebook. Draw once per active notebook in a new random order.
    func interleavedByBook(after previous: MemoCard? = nil) -> [MemoCard] {
        var decks = [[MemoCard]](Dictionary(grouping: reversed(), by: \.bookID).values)
        guard decks.count > 1 else {
            guard count > 1, first?.id == previous?.id else { return self }
            var cards = self
            cards.swapAt(0, 1)
            return cards
        }

        var result: [MemoCard] = []
        result.reserveCapacity(count)
        var lastBookID = previous?.bookID
        while decks.count > 1 {
            decks.shuffle()
            if decks[0].last?.bookID == lastBookID {
                decks.swapAt(0, Int.random(in: 1..<decks.count))
            }
            for index in decks.indices {
                result.append(decks[index].removeLast())
            }
            lastBookID = result.last?.bookID
            decks.removeAll(where: \.isEmpty)
        }
        if let remaining = decks.first { result.append(contentsOf: remaining.reversed()) }
        return result
    }
}

/// One pass through the selected items. Each card keeps its own scheduling rules.
public struct FreeReview: Sendable {
    public let cards: [MemoCard]
    private let bookIDs: Set<UUID>
    public var isSingleNotebook: Bool { bookIDs.count == 1 }
    private let modes: [UUID: StudyMode]

    fileprivate init?(items: [MemoCard], in bookIDs: Set<UUID>, queue: StudyQueue, after previous: MemoCard? = nil) {
        // Both the first pass and later passes must drop archived cards.
        let available = items.filter { !$0.mastered }
        guard !available.isEmpty else { return nil }
        let extra = Set(queue.freeCards.map(\.id))
        let daily = Set(queue.cards.map(\.id))
        var modes: [UUID: StudyMode] = [:]
        var extras: [MemoCard] = []
        var pending: [MemoCard] = []
        var replay: [MemoCard] = []
        for card in available.shuffled() {
            if extra.contains(card.id) {
                modes[card.id] = .free
                extras.append(card)
            } else if daily.contains(card.id) {
                modes[card.id] = .daily
                pending.append(card)
            } else {
                replay.append(card)
            }
        }
        self.cards = (extras + pending + replay).interleavedByBook(after: previous)
        self.bookIDs = bookIDs
        self.modes = modes
    }

    /// A repeat is for practice only.
    public func gradingMode(for id: UUID) -> StudyMode? { modes[id] }

    /// Keep the chosen set even when items move from new to learned on the first pass.
    public func nextPass(in library: MemoLibrary, at date: Date = Date(),
                         calendar: Calendar = .current) -> FreeReview? {
        let ids = Set(cards.map(\.id))
        let items = library.cards.filter {
            (bookIDs.isEmpty || bookIDs.contains($0.bookID)) && ids.contains($0.id)
        }
        return FreeReview(items: items, in: bookIDs,
                          queue: library.queue(at: date, calendar: calendar), after: cards.last)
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

    /// Only today's completed tasks consume today's limits. Looking at the queue never
    /// reschedules an overdue item or carries unused slots forward from another day.
    public func queue(at now: Date = Date(), calendar: Calendar = .current) -> StudyQueue {
        let start = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: start)!
        func today(_ value: Date?) -> Bool {
            value.map { start <= $0 && $0 < tomorrow } ?? false
        }
        var learned: [MemoCard] = []
        var reviewed: [MemoCard] = []
        var practiced = 0
        var pending: [MemoCard] = []
        var new: [MemoCard] = []
        for card in cards {
            if today(card.lastReview) {
                if card.lastMode == .free { practiced += 1 }
                else if today(card.started) { learned.append(card) }
                else if card.started != nil { reviewed.append(card) }
                continue
            }
            guard !card.mastered else { continue }
            if card.started == nil { new.append(card) }
            else if let due = card.due, due < tomorrow { pending.append(card) }
        }
        // Earlier due dates always win. Notebook order only breaks ties.
        pending.sort { ($0.due ?? now) < ($1.due ?? now) }
        var rng = DailyShuffle(seed: UInt64(calendar.ordinality(of: .day, in: .era, for: start) ?? 0))
        let bookIDs = books.map(\.id).shuffled(using: &rng)
        let order = Dictionary(zip(bookIDs, bookIDs.indices), uniquingKeysWith: min)
        let due = pending.dailySelection(limit: plan.reviewLimit, completed: reviewed, bookOrder: order)
        let fresh = new.dailySelection(limit: plan.newLimit, completed: learned, bookOrder: order)
        let scheduled = Set((due + fresh).map(\.id))
        let freeCards = cards.filter {
            !$0.mastered && !scheduled.contains($0.id) &&
            !today($0.started) && !today($0.lastReview)
        }
        return StudyQueue(due: due, fresh: fresh, reviewedCards: reviewed, learnedCards: learned,
                          practiced: practiced, freeCards: freeCards)
    }

    public func freeReview(_ filter: StudyQueue.PracticeFilter = .mixed, in bookID: UUID? = nil,
                           at date: Date = Date(), calendar: Calendar = .current) -> FreeReview? {
        freeReview(filter, in: bookID.map { [$0] } ?? [], at: date, calendar: calendar)
    }

    /// An empty selection includes all notebooks.
    public func freeReview(_ filter: StudyQueue.PracticeFilter = .mixed, in bookIDs: Set<UUID>,
                           at date: Date = Date(), calendar: Calendar = .current) -> FreeReview? {
        let items = cards.filter {
            (bookIDs.isEmpty || bookIDs.contains($0.bookID)) && filter.includes($0)
        }
        return FreeReview(items: items, in: bookIDs, queue: queue(at: date, calendar: calendar))
    }

    /// A late rating completes exactly one milestone. Shift the remaining milestones by
    /// the delay so the user gets the full next interval instead of a catch-up review.
    @discardableResult
    public mutating func grade(_ id: UUID, _ result: Recall, mode: StudyMode = .daily, at date: Date = Date(),
                               calendar: Calendar = .current) -> Bool {
        let tasks = queue(at: date, calendar: calendar)
        let eligible = mode == .free ? tasks.freeCards : tasks.cards
        guard eligible.contains(where: { $0.id == id }),
              let i = cards.firstIndex(where: { $0.id == id }) else { return false }
        var card = cards[i]
        let today = calendar.startOfDay(for: date)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let isNew = card.started == nil
        if isNew { card.started = today }
        card.lastReview = date
        card.lastMode = mode
        card.recall = result
        let days = card.effectiveDays(in: plan)
        switch result {
        case .missed:
            card.cycleStart = today
            card.step = 0
            card.due = tomorrow
        case .unsure:
            card.due = tomorrow
        case .known:
            if !isNew {
                if days.indices.contains(card.step),
                   let resumed = calendar.date(byAdding: .day, value: -days[card.step], to: today),
                   resumed > (card.cycleStart ?? card.started ?? today) {
                    card.cycleStart = resumed
                }
                card.step += 1
            }
            if card.step >= days.count {
                card.mastered = true
                card.due = nil
            } else {
                let anchor = card.cycleStart ?? card.started ?? today
                let target = calendar.date(byAdding: .day, value: days[card.step], to: anchor) ?? tomorrow
                card.due = max(tomorrow, target)
            }
        }
        cards[i] = card
        return true
    }

    public mutating func restart(_ id: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[i].resetToNew()
    }

    /// Undo today's review and new-study records so the home loop can start over.
    /// Items started earlier keep their learning stage and are due again today;
    /// items first learned today revert to fresh.
    public mutating func resetToday(at date: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: date)
        for i in cards.indices {
            var card = cards[i]
            let reviewedToday = card.lastReview.map { calendar.isDate($0, inSameDayAs: date) } ?? false
            let startedToday = card.started.map { calendar.isDate($0, inSameDayAs: date) } ?? false
            guard reviewedToday || startedToday else { continue }
            card.lastReview = nil
            card.lastMode = nil
            if card.mastered {
                cards[i] = card
                continue
            }
            card.recall = nil
            if startedToday {
                card.started = nil
                card.cycleStart = nil
                card.due = nil
                card.step = 0
            } else {
                card.due = today
            }
            cards[i] = card
        }
    }

    /// Move a card to the given stage index into `plan.stageDays`.
    public mutating func setStage(_ id: UUID, stageIndex: Int, at date: Date = Date(),
                                  calendar: Calendar = .current) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[i].applyStage(stageIndex, plan: plan, at: date, calendar: calendar)
    }

    /// Validate the destination before applying a single or multi-card move.
    public mutating func move(_ ids: Set<UUID>, to destination: UUID?, calendar: Calendar = .current) {
        if let destination, !books.contains(where: { $0.id == destination }) { return }
        for i in cards.indices where ids.contains(cards[i].id) {
            cards[i].move(to: destination, plan: plan, calendar: calendar)
        }
    }

    /// 直接把条目标记为已掌握（不经过复习评分），用于详情页手动归档。
    public mutating func markMastered(_ id: UUID) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[i].move(to: nil, plan: plan)
    }

    public func visibleCards(in bookID: UUID?) -> [MemoCard] {
        cards.filter { card in
            guard let bookID else { return card.mastered }
            return card.isVisible(in: bookID, plan: plan)
        }
    }

    public mutating func deleteBook(_ id: UUID) {
        books.removeAll { $0.id == id }
        cards.removeAll { $0.bookID == id && !$0.mastered }
    }

    public mutating func addText(_ text: String, to bookID: UUID, format: BatchFormat? = nil) {
        guard books.contains(where: { $0.id == bookID }) else { return }
        let entries = (format ?? BatchFormat.detect(text)).entries(in: text)
        cards.insert(contentsOf: entries.map {
            MemoCard(bookID: bookID, front: $0.front, back: $0.back)
        }, at: 0)
    }
}

public enum BatchFormat: Hashable, Sendable {
    case lines, paragraphs

    public static func detect(_ text: String) -> Self {
        guard !text.contains("\t") else { return .lines }
        return text.range(of: #"\R[ \t]*\R"#, options: .regularExpression) == nil ? .lines : .paragraphs
    }

    public func entries(in text: String) -> [(front: String, back: String)] {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if self == .lines {
            return lines.compactMap { line in
                let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                let front = fields[0].trimmingCharacters(in: .whitespaces)
                guard !front.isEmpty else { return nil }
                return (front, fields.count == 2 ? fields[1].trimmingCharacters(in: .whitespaces) : "")
            }
        }
        var result: [(String, String)] = []
        var paragraph: [Substring] = []
        for line in lines + [""] {
            if line.allSatisfy(\.isWhitespace) {
                if !paragraph.isEmpty {
                    result.append((paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespaces), ""))
                    paragraph.removeAll(keepingCapacity: true)
                }
            } else {
                paragraph.append(line)
            }
        }
        return result
    }
}
