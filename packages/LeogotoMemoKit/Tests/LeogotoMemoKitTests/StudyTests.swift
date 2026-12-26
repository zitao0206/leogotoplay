import XCTest
import LeoAgent
@testable import LeogotoMemoKit

final class StudyTests: XCTestCase {
    private var cal: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return cal
    }
    private func day(_ n: Int) -> Date {
        let start = cal.date(from: DateComponents(year: 2026, month: 3, day: 27))!
        return cal.date(byAdding: .day, value: n, to: start)!
    }

    func testBatchLinesAndParagraphs() {
        let book = Notebook(title: "Words")
        var library = MemoLibrary(books: [book])
        library.addText("baptize\nbeneath\nbenign", to: book.id)
        XCTAssertEqual(library.cards.map(\.front), ["baptize", "beneath", "benign"])
        XCTAssertTrue(library.cards.allSatisfy { $0.bookID == book.id && $0.started == nil })
        let rows = BatchFormat.lines.entries(in: "\tignored\r\n take off \t 起飞 \r\n\r\n A sentence. \n")
        XCTAssertEqual(rows.map(\.front), ["take off", "A sentence."])
        XCTAssertEqual(rows.map(\.back), ["起飞", ""])
        XCTAssertTrue(BatchFormat.lines.entries(in: " \n\t\n").isEmpty)
        let source = "Title\r\nBody\r\n  \r\nNext"
        XCTAssertEqual(BatchFormat.detect(source).entries(in: source).map(\.front), ["Title\nBody", "Next"])
        XCTAssertEqual(BatchFormat.lines.entries(in: source).count, 3)
        XCTAssertEqual(BatchFormat.detect("one\r\ntwo"), .lines)
    }

    func testSampleAndDailyCaps() {
        var lib = MemoLibrary.sample(at: day(0), calendar: cal)
        let q = lib.queue(at: day(0), calendar: cal)
        XCTAssertEqual(q.due.count, 5)
        XCTAssertEqual(q.cards.count, 11)
        XCTAssertEqual(lib.visibleCards(in: nil).count, 4)
        lib.plan.newLimit = 5
        lib.plan.reviewLimit = 2
        for item in lib.queue(at: day(0), calendar: cal).cards {
            XCTAssertTrue(lib.grade(item.id, .known, at: day(0), calendar: cal))
            XCTAssertFalse(lib.grade(item.id, .known, at: day(0), calendar: cal))
        }
        let completed = lib.queue(at: day(0), calendar: cal)
        XCTAssertTrue(completed.cards.isEmpty)
        XCTAssertEqual(completed.progress, 1)
        XCTAssertEqual(completed.learned, 5)
        XCTAssertEqual(completed.reviewed, 2)
        XCTAssertEqual(lib.queue(at: day(1), calendar: cal).fresh.count, 1)
    }

    func testMilestonesAcrossDSTAndGraduation() {
        let book = Notebook(title: "test")
        let card = MemoCard(bookID: book.id, front: "apple")
        var lib = MemoLibrary(books: [book], cards: [card])
        XCTAssertTrue(lib.grade(card.id, .known, at: day(0), calendar: cal))
        for d in [1,2,4,7,15,30] {
            XCTAssertEqual(lib.cards[0].due, day(d))
            XCTAssertTrue(lib.grade(card.id, .known, at: day(d), calendar: cal))
        }
        XCTAssertTrue(lib.visibleCards(in: book.id).isEmpty)
        lib.plan.archiveMastered = false
        XCTAssertTrue(lib.visibleCards(in: book.id)[0].mastered)
        XCTAssertTrue(lib.queue(at: day(70), calendar: cal).cards.isEmpty)
        lib.restart(card.id)
        XCTAssertEqual(lib.queue(at: day(70), calendar: cal).fresh.count, 1)
    }

    func testResetTodayRevertsSessionProgress() {
        let book = Notebook(title: "test")
        let fresh = MemoCard(bookID: book.id, front: "apple")
        let learned = MemoCard(bookID: book.id, front: "banana")
        var lib = MemoLibrary(books: [book], cards: [fresh, learned])
        XCTAssertTrue(lib.grade(learned.id, .known, at: day(-1), calendar: cal))
        XCTAssertTrue(lib.grade(fresh.id, .known, at: day(0), calendar: cal))
        XCTAssertTrue(lib.grade(learned.id, .known, at: day(0), calendar: cal))
        let done = lib.queue(at: day(0), calendar: cal)
        XCTAssertEqual(done.learned, 1)
        XCTAssertEqual(done.reviewed, 1)
        lib.resetToday(at: day(0), calendar: cal)
        let queue = lib.queue(at: day(0), calendar: cal)
        XCTAssertEqual(queue.learned, 0)
        XCTAssertEqual(queue.reviewed, 0)
        XCTAssertNil(lib.cards[0].started)
        XCTAssertNotNil(lib.cards[1].started)
        XCTAssertEqual(lib.cards[1].due, day(0))
        XCTAssertNil(lib.cards[1].lastReview)
        XCTAssertNil(lib.cards[1].lastMode)
    }

    func testSetStageJumpsToMilestone() {
        let book = Notebook(title: "test")
        let card = MemoCard(bookID: book.id, front: "apple")
        var lib = MemoLibrary(books: [book], cards: [card])
        // D4 is stage index 3 in [0,1,2,4,7,15,30]
        lib.setStage(card.id, stageIndex: 3, at: day(0), calendar: cal)
        let learned = lib.cards[0]
        XCTAssertEqual(learned.started, day(0))
        XCTAssertEqual(learned.step, 3)
        XCTAssertEqual(learned.stageDay(in: lib.plan), 4)
        // D0 keeps the card learned once, pending the review cycle.
        lib.setStage(card.id, stageIndex: 0, at: day(0), calendar: cal)
        let pending = lib.cards[0]
        XCTAssertEqual(pending.started, day(0))
        XCTAssertEqual(pending.step, 0)
        XCTAssertEqual(pending.stageDay(in: lib.plan), 0)
        XCTAssertNotNil(pending.due)
        // Restart clears every study trace back to a fresh word.
        lib.restart(card.id)
        let fresh = lib.cards[0]
        XCTAssertNil(fresh.started)
        XCTAssertNil(fresh.due)
        XCTAssertEqual(fresh.step, 0)
        XCTAssertNil(fresh.stageIndex(in: lib.plan))
    }

    func testDailyWorkloadOver32Days() {
        let book = Notebook(title: "Daily")
        let cards = (1...320).map { MemoCard(bookID: book.id, front: String($0)) }
        for limit in [50, 60] {
            var lib = MemoLibrary(books: [book], cards: cards)
            lib.plan.reviewLimit = limit
            for i in 0..<32 {
                let now = day(i)
                let q = lib.queue(at: now, calendar: cal)
                let scheduled = [1, 2, 4, 7, 15, 30].filter { $0 <= i }.count * 10
                XCTAssertEqual(q.due.count, min(limit, scheduled), "day \(i + 1)")
                XCTAssertEqual(q.fresh.count, 10)
                for card in q.cards {
                    XCTAssertTrue(lib.grade(card.id, .known, at: now, calendar: cal))
                }
                XCTAssertTrue(lib.queue(at: now, calendar: cal).cards.isEmpty)
            }
            // With a limit of 50, day 31 defers the 10 newest reviews. They take
            // their first step on day 32, so their second step cannot also occur
            // that day. Two missed slots per card do not mean two overdue cards.
            let overdue = lib.cards.filter { ($0.due ?? .distantFuture) < day(32) }
            XCTAssertEqual(overdue.count, limit == 50 ? 10 : 0)
            let completedSteps = lib.cards.reduce(0) { $0 + $1.step }
            let unconstrainedSteps = [1, 2, 4, 7, 15, 30].reduce(0) { $0 + (32 - $1) * 10 }
            XCTAssertEqual(unconstrainedSteps - completedSteps, limit == 50 ? 20 : 0)
            XCTAssertEqual(lib.queue(at: day(32), calendar: cal).due.first?.due,
                           day(limit == 50 ? 31 : 32))
        }
    }

    func testCustomAndMissed() {
        var lib = MemoLibrary.sample(at: day(0), calendar: cal)
        lib.plan.setDays([3, 1, 0, 3, -1])
        lib.plan.setDays([])
        XCTAssertEqual(lib.plan.days, [1,3])
        let id = lib.cards[0].id
        XCTAssertTrue(lib.grade(id, .unsure, at: day(0), calendar: cal))
        XCTAssertEqual(lib.cards[0].due, day(1))
        XCTAssertTrue(lib.grade(id, .missed, at: day(1), calendar: cal))
        XCTAssertEqual(lib.cards[0].due, day(2))
    }

    func testFileAndRepository() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = MemoRepository(url: dir.appendingPathComponent("deck.json"))
        let book = Notebook(title: "test")
        var lib = MemoLibrary(books: [book])
        lib.addText("one\t1\r\ntwo\t2", to: book.id)
        lib.addText("Title\nBody\n\nOther", to: book.id)
        XCTAssertEqual(lib.cards.map(\.front), ["Title\nBody", "Other", "one", "two"])
        XCTAssertEqual(lib.cards[3].back, "2")
        try repo.save(lib)
        XCTAssertEqual(try repo.load(), lib)
        lib.deleteBook(book.id)
        XCTAssertTrue(lib.cards.isEmpty)
        try Data("invalid".utf8).write(to: repo.url)
        XCTAssertThrowsError(try repo.load())
    }

    func testHintOnlyUsesCurrentFront() async throws {
        struct Spy: TextAgent {
            func reply(instruction: String, input: String) async throws -> String { input }
        }
        let card = MemoCard(bookID: UUID(), front: "front", back: "private translation")
        let result = try await MemoCoach(agent: Spy()).hint(for: card, language: "en")
        XCTAssertEqual(result, "front")
    }

    private struct FixedAgent: TextAgent {
        let reply: String
        func reply(instruction: String, input: String) async throws -> String { reply }
    }

    func testWordTranslationPrependsHeadword() async throws {
        let agent = FixedAgent(reply: "[kraɪˈtɪriə] n. 标准\n- The criteria are strict.")
        let result = try await MemoCoach(agent: agent).translate("criteria", to: "zh-Hans")
        XCTAssertEqual(result, "criteria [kraɪˈtɪriə] n. 标准\n- The criteria are strict.")
    }

    func testSentenceTranslationStaysPlain() async throws {
        let agent = FixedAgent(reply: "早上好！")
        let result = try await MemoCoach(agent: agent).translate("Good morning!", to: "zh-Hans")
        XCTAssertEqual(result, "早上好！")
    }

    func testFreeRoundKeepsDailyProgressSeparate() throws {
        let book = Notebook(title: "Words")
        let words = (0..<15).map { MemoCard(bookID: book.id, front: "word\($0)") }
        var lib = MemoLibrary(books: [book], cards: words)
        lib.plan.newLimit = 1
        lib.plan.reviewLimit = 1
        func queue() -> StudyQueue { lib.queue(at: day(1), calendar: cal) }
        XCTAssertNil(words[0].stageDay(in: lib.plan))
        XCTAssertTrue(lib.grade(words[0].id, .known, at: day(0), calendar: cal))
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 0)
        XCTAssertEqual(queue().freeCards.count, 13)
        XCTAssertFalse(lib.grade(words[0].id, .known, mode: .free, at: day(1), calendar: cal))
        XCTAssertFalse(lib.grade(words[1].id, .known, mode: .free, at: day(1), calendar: cal))
        XCTAssertTrue(lib.grade(words[0].id, .known, at: day(1), calendar: cal))
        XCTAssertEqual(queue().progress, 0.5)
        XCTAssertEqual(queue().freeCards.count, 13)
        XCTAssertTrue(lib.grade(words[1].id, .known, at: day(1), calendar: cal))
        XCTAssertTrue(queue().isComplete)
        XCTAssertEqual(queue().freeCards.count, 13)
        let round = queue().freeRound(.newItems)
        XCTAssertEqual(round.count, 13)
        XCTAssertEqual(Set(round.map(\.id)).count, 13)
        XCTAssertTrue(queue().freeRound(.learnedItems).isEmpty)
        XCTAssertFalse(lib.grade(words[0].id, .known, mode: .free, at: day(1), calendar: cal))
        XCTAssertFalse(lib.grade(words[1].id, .known, mode: .free, at: day(1), calendar: cal))
        let id = try XCTUnwrap(round.first?.id)
        XCTAssertFalse(lib.grade(id, .known, at: day(1), calendar: cal))
        XCTAssertTrue(lib.grade(id, .known, mode: .free, at: day(1), calendar: cal))
        XCTAssertFalse(lib.grade(id, .known, mode: .free, at: day(1), calendar: cal))
        let first = try XCTUnwrap(lib.cards.first { $0.id == id })
        XCTAssertEqual(first.stageDay(in: lib.plan), 0)
        XCTAssertEqual(first.due, day(2))
        XCTAssertEqual(queue().freeCards.count, 12)
        XCTAssertEqual(queue().progress, 1)
        XCTAssertEqual(queue().reviewed, 1)
        XCTAssertEqual(queue().learned, 1)
        XCTAssertEqual(queue().practiced, 1)
        let copy = try JSONDecoder().decode(MemoLibrary.self, from: JSONEncoder().encode(lib))
        XCTAssertEqual(copy, lib)
        XCTAssertEqual(copy.queue(at: day(1), calendar: cal).practiced, 1)
        XCTAssertEqual(copy.queue(at: day(2), calendar: cal).practiced, 0)
    }

    func testDirectFreeReviewBeforeAndAfterDailyTasks() throws {
        let book = Notebook(title: "Words")
        let words = ["one", "two", "three"].map { MemoCard(bookID: book.id, front: $0) }
        var lib = MemoLibrary(books: [book], cards: words)
        lib.plan.newLimit = 1
        func round() throws -> FreeReview {
            try XCTUnwrap(lib.freeReview(at: day(0), calendar: cal))
        }
        let first = try round()
        XCTAssertEqual(first.cards.count, words.count)
        XCTAssertEqual(first.gradingMode(for: words[0].id), .daily)
        XCTAssertEqual(Set(first.cards.prefix(2).map(\.id)), Set(words.dropFirst().map(\.id)))
        for card in first.cards {
            let mode = try XCTUnwrap(first.gradingMode(for: card.id))
            XCTAssertTrue(lib.grade(card.id, .known, mode: mode, at: day(0), calendar: cal))
        }
        let queue = lib.queue(at: day(0), calendar: cal)
        XCTAssertEqual(queue.practiced, 2)
        XCTAssertEqual(queue.learned, 1)
        XCTAssertTrue(queue.isComplete)
        let replay = try round()
        XCTAssertTrue(replay.cards.allSatisfy { replay.gradingMode(for: $0.id) == nil })
        XCTAssertEqual(Set(replay.cards.map(\.id)), Set(words.map(\.id)))
        XCTAssertTrue(lib.cards.allSatisfy { $0.stageDay(in: lib.plan) == 0 })
    }

    func testFreeReviewMixesUnequalNotebooksAcrossPasses() throws {
        let books = ["Short", "Medium", "Large", "Sentences"].map { Notebook(title: $0) }
        let words = zip(books, [1, 3, 40]).flatMap { book, count in
            (0..<count).map { MemoCard(bookID: book.id, front: "\(book.title)-\($0)") }
        }
        var lib = MemoLibrary(books: books, cards: words + [
            MemoCard(bookID: books[3].id, front: "A sentence.")
        ])
        // One daily slot per active notebook. The medium book has only replays.
        lib.plan.newLimit = 3
        for i in lib.cards.indices where lib.cards[i].bookID == books[1].id {
            lib.cards[i].started = day(0)
            lib.cards[i].lastMode = .free
            lib.cards[i].lastReview = day(0)
            lib.cards[i].due = day(1)
        }
        var pass = try XCTUnwrap(lib.freeReview(at: day(0), calendar: cal))
        XCTAssertEqual(pass.gradingMode(for: words[0].id), .daily)
        XCTAssertNil(pass.gradingMode(for: words[1].id))
        XCTAssertEqual(pass.gradingMode(for: words[4].id), .daily)
        XCTAssertEqual(pass.gradingMode(for: words[5].id), .free)
        for _ in 0..<8 {
            let ids = pass.cards.map(\.bookID)
            XCTAssertEqual(pass.cards.count, lib.cards.count)
            XCTAssertEqual(Set(pass.cards.map(\.id)), Set(lib.cards.map(\.id)))
            XCTAssertEqual(Set(ids.prefix(4)), Set(books.map(\.id)))
            for start in [4, 6] {
                XCTAssertNotEqual(ids[start - 1], ids[start])
                XCTAssertEqual(Set(ids[start...start + 1]), [books[1].id, books[2].id])
            }
            XCTAssertTrue(ids.dropFirst(8).allSatisfy { $0 == books[2].id })
            pass = try XCTUnwrap(pass.nextPass(in: lib, at: day(0), calendar: cal))
            XCTAssertNotEqual(pass.cards.first?.bookID, ids.last)
        }
    }

    func testNewWordPracticeDrawsOncePerAvailableNotebook() throws {
        let books = ["First", "Second", "Third"].map { Notebook(title: $0) }
        let words = books.flatMap { book in
            (0..<6).map { MemoCard(bookID: book.id, front: "word\($0)") }
        }
        var lib = MemoLibrary(books: books, cards: words)
        lib.plan.newLimit = 0
        let queue = lib.queue(at: day(0), calendar: cal)
        let session = try XCTUnwrap(lib.freeReview(.newItems, at: day(0), calendar: cal))
        for cards in [queue.freeRound(.newItems), session.cards] {
            XCTAssertEqual(cards.count, words.count)
            XCTAssertEqual(Set(cards.map(\.id)), Set(words.map(\.id)))
            for start in stride(from: 0, to: cards.count, by: books.count) {
                XCTAssertEqual(Set(cards[start..<start + books.count].map(\.bookID)), Set(books.map(\.id)))
            }
            for (a, b) in zip(cards, cards.dropFirst()) { XCTAssertNotEqual(a.bookID, b.bookID) }
        }
    }

    func testParagraphTitleRoundTripAndFallback() throws {
        var card = MemoCard(bookID: UUID(), front: "First line\nSecond line")
        XCTAssertEqual(card.title, "First line")
        card.paragraphTitle = "   "
        XCTAssertEqual(card.title, "First line")
        card.paragraphTitle = "Heading"
        let saved = try JSONDecoder().decode(MemoCard.self, from: JSONEncoder().encode(card))
        XCTAssertEqual(saved.title, "Heading")
        XCTAssertEqual(saved.front, card.front)
        card.kind = .sentence
        XCTAssertEqual(card.title, "First line")
    }

    func testMultipleNotebookReviewKeepsScopeAcrossPasses() throws {
        let books = ["A", "B", "C"].map { Notebook(title: $0) }
        let cards = books.map { MemoCard(bookID: $0.id, front: $0.title) }
        var library = MemoLibrary(books: books, cards: cards)
        let pass = try XCTUnwrap(library.freeReview(.newItems, in: [books[0].id, books[2].id]))
        XCTAssertEqual(Set(pass.cards.map(\.id)), [cards[0].id, cards[2].id])
        library.cards[0].bookID = books[1].id
        XCTAssertEqual(pass.nextPass(in: library)?.cards.map(\.id), [cards[2].id])
    }

    func testUnlimitedReviewRespectsNotebookAndRefreshesProgressBetweenPasses() throws {
        let book = Notebook(title: "Core")
        let other = Notebook(title: "Other")
        let words = (0..<137).map { MemoCard(bookID: book.id, front: "word\($0)") }
        let items = words + [MemoCard(bookID: book.id, front: "A sample sentence.")]
        let outside = MemoCard(bookID: other.id, front: "outside")
        var lib = MemoLibrary(books: [book, other], cards: items + [outside])
        lib.plan.newLimit = 5
        func review(_ filter: StudyQueue.PracticeFilter) throws -> FreeReview {
            try XCTUnwrap(lib.freeReview(filter, in: book.id, at: day(0), calendar: cal))
        }
        XCTAssertEqual(lib.freeReview(at: day(0), calendar: cal)?.cards.count, 139)
        XCTAssertNil(lib.freeReview(in: UUID(), at: day(0), calendar: cal))
        let pass = try review(.newItems)
        XCTAssertEqual(pass.cards.count, 138)
        XCTAssertEqual(Set(pass.cards.map(\.id)), Set(items.map(\.id)))
        for word in pass.cards {
            let mode = try XCTUnwrap(pass.gradingMode(for: word.id))
            XCTAssertTrue(lib.grade(word.id, .known, mode: mode, at: day(0), calendar: cal))
        }
        XCTAssertEqual(lib.queue(at: day(0), calendar: cal).learned, 4)
        XCTAssertEqual(lib.queue(at: day(0), calendar: cal).fresh, [outside])
        XCTAssertEqual(lib.queue(at: day(0), calendar: cal).practiced, 134)
        XCTAssertEqual(try review(.learnedItems).cards.count, 138)
        var current = pass
        for _ in 0..<4 {
            let next = try XCTUnwrap(current.nextPass(in: lib, at: day(0), calendar: cal))
            XCTAssertNotEqual(next.cards.first?.id, current.cards.last?.id)
            XCTAssertEqual(next.cards.count, 138)
            XCTAssertEqual(Set(next.cards.map(\.id)), Set(items.map(\.id)))
            XCTAssertTrue(next.cards.allSatisfy { next.gradingMode(for: $0.id) == nil && $0.stageDay(in: lib.plan) == 0 })
            current = next
        }
        lib.cards[0].bookID = other.id
        let afterMove = try XCTUnwrap(current.nextPass(in: lib, at: day(0), calendar: cal))
        XCTAssertEqual(afterMove.cards.count, 137)
        XCTAssertTrue(afterMove.cards.allSatisfy { $0.bookID == book.id })
    }

    func testSingleWordRepeatsWithoutAdvancingTwice() throws {
        let book = Notebook(title: "Solo")
        let word = MemoCard(bookID: book.id, front: "alone")
        var lib = MemoLibrary(books: [book], cards: [word])
        let pass = try XCTUnwrap(lib.freeReview(in: book.id, at: day(0), calendar: cal))
        XCTAssertTrue(lib.grade(word.id, .known, at: day(0), calendar: cal))
        let next = try XCTUnwrap(pass.nextPass(in: lib, at: day(0), calendar: cal))
        XCTAssertNil(next.gradingMode(for: word.id))
        XCTAssertEqual(next.cards.first?.stageDay(in: lib.plan), 0)
        XCTAssertEqual(next.nextPass(in: lib, at: day(1), calendar: cal)?.gradingMode(for: word.id), .daily)
        lib.deleteBook(book.id)
        XCTAssertNil(next.nextPass(in: lib, at: day(1), calendar: cal))
    }

    func testDirectFreeReviewWithNoItemsThenOnlyASentenceAndArchivedItems() throws {
        let book = Notebook(title: "Mixed")
        var lib = MemoLibrary(books: [book])
        XCTAssertNil(lib.freeReview(at: day(0), calendar: cal))
        let sentence = MemoCard(bookID: book.id, front: "How are you?")
        lib.cards.append(sentence)
        XCTAssertEqual(lib.freeReview(at: day(0), calendar: cal)?.cards, [sentence])
        let word = MemoCard(bookID: book.id, front: "example")
        lib.cards.append(word)
        lib.markMastered(word.id)
        let replay = try XCTUnwrap(lib.freeReview(at: day(0), calendar: cal))
        XCTAssertEqual(replay.cards.map(\.id), [sentence.id])
        XCTAssertEqual(replay.gradingMode(for: sentence.id), .daily)
        XCTAssertNil(replay.gradingMode(for: word.id))
        XCTAssertTrue(lib.cards[1].mastered)
    }

    func testFreePracticeAdvancesD1AndReschedulesFutureReviews() {
        let book = Notebook(title: "Words")
        let words = ["one", "two", "three", "four"].map { MemoCard(bookID: book.id, front: $0) }
        var lib = MemoLibrary(books: [book], cards: words)
        for word in words { XCTAssertTrue(lib.grade(word.id, .known, at: day(0), calendar: cal)) }
        lib.plan.reviewLimit = 1
        XCTAssertTrue(lib.grade(words[0].id, .known, at: day(1), calendar: cal))
        let extra = lib.queue(at: day(1), calendar: cal).freeRound(.learnedItems)
        XCTAssertEqual(Set(extra.map(\.id)), Set(words.dropFirst().map(\.id)))
        for index in 1...3 {
            XCTAssertTrue(lib.grade(words[index].id, .known, mode: .free, at: day(1), calendar: cal))
            XCTAssertEqual(lib.cards[index].stageDay(in: lib.plan), 1)
            XCTAssertEqual(lib.cards[index].due, day(2))
        }
        lib.plan.reviewLimit = 4
        for word in words { XCTAssertTrue(lib.grade(word.id, .known, at: day(2), calendar: cal)) }
        XCTAssertEqual(lib.cards[0].due, day(4))
        XCTAssertTrue(lib.queue(at: day(3), calendar: cal).isComplete)
        XCTAssertEqual(lib.queue(at: day(3), calendar: cal).progress, 1)
        XCTAssertTrue(lib.grade(words[0].id, .known, mode: .free, at: day(3), calendar: cal))
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 4)
        XCTAssertEqual(lib.cards[0].due, day(7))
        XCTAssertTrue(lib.grade(words[1].id, .unsure, mode: .free, at: day(3), calendar: cal))
        XCTAssertEqual(lib.cards[1].stageDay(in: lib.plan), 2)
        XCTAssertEqual(lib.cards[1].due, day(4))
        XCTAssertTrue(lib.grade(words[2].id, .missed, mode: .free, at: day(3), calendar: cal))
        XCTAssertEqual(lib.cards[2].stageDay(in: lib.plan), 0)
        XCTAssertEqual(lib.cards[2].due, day(4))
        lib.restart(words[2].id)
        XCTAssertNil(lib.cards[2].stageDay(in: lib.plan))
        XCTAssertNil(lib.cards[2].lastMode)
    }

    func testFreePoolIncludesSentencesAndParagraphsAndSupportsCustomPlan() throws {
        let book = Notebook(title: "Mixed")
        let cards = [MemoCard(bookID: book.id, front: "apple"),
                     MemoCard(bookID: book.id, front: "fox"),
                     MemoCard(bookID: book.id, front: "How are you?"),
                     MemoCard(bookID: book.id, front: "a\nb")]
        var lib = MemoLibrary(books: [book], cards: cards)
        lib.plan.setDays([3])
        lib.plan.newLimit = 1
        XCTAssertTrue(lib.grade(cards[0].id, .known, at: day(0), calendar: cal))
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 0)
        XCTAssertEqual(lib.cards[0].due, day(3))
        lib.markMastered(cards[1].id)
        lib.plan.archiveMastered = false
        lib.plan.newLimit = 0
        let pool = lib.queue(at: day(1), calendar: cal).freeCards
        XCTAssertEqual(pool.map(\.id), [cards[0].id, cards[2].id, cards[3].id])
        XCTAssertTrue(lib.grade(cards[0].id, .known, mode: .free, at: day(1), calendar: cal))
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 30)
        XCTAssertTrue(lib.cards[0].mastered)
        XCTAssertEqual(lib.queue(at: day(2), calendar: cal).freeCards, Array(cards.suffix(2)))
        let legacy = try JSONEncoder().encode(cards)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("lastMode"))
        XCTAssertEqual(try JSONDecoder().decode([MemoCard].self, from: legacy), cards)
    }

    func testPerCardCustomIntervals() {
        let book = Notebook(title: "test")
        var card = MemoCard(bookID: book.id, front: "apple")
        card.setCustomDays([15, 3, 7])
        var lib = MemoLibrary(books: [book], cards: [card])
        XCTAssertEqual(lib.cards[0].effectiveDays(in: lib.plan), [3, 7, 15])
        // Apply the second custom stage: due 7 days after the anchor.
        lib.setStage(card.id, stageIndex: 1, at: day(0), calendar: cal)
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 3)
        XCTAssertEqual(lib.cards[0].due, day(7))
        // Drop the custom schedule: fall back to the global plan.
        lib.cards[0].setCustomDays([])
        XCTAssertNil(lib.cards[0].customDays)
        XCTAssertEqual(lib.cards[0].effectiveDays(in: lib.plan), lib.plan.days)
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 1)
    }
}
