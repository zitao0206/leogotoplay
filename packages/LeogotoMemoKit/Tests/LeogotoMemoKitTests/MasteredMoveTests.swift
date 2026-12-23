import XCTest
@testable import LeogotoMemoKit

final class MasteredMoveTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return cal
    }

    private func day(_ offset: Int) -> Date {
        let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 27))!
        return calendar.date(byAdding: .day, value: offset, to: start)!
    }

    func testMoveBackAfterReloadRestoresStageDateAndContent() throws {
        let a = Notebook(title: "Words")
        let b = Notebook(title: "Other")
        var card = MemoCard(bookID: a.id, front: "apple", back: "苹果")
        card.memo = "fruit"
        var lib = MemoLibrary(books: [a, b], cards: [card])
        for d in [0, 1, 2] {
            XCTAssertTrue(lib.grade(card.id, .known, at: day(d), calendar: calendar))
        }
        let before = lib.cards[0]
        XCTAssertEqual(before.stageDay(in: lib.plan), 2)
        XCTAssertEqual(before.due, day(4))
        lib.plan.archiveMastered = false
        lib.move([card.id], to: nil)
        lib.markMastered(card.id)
        XCTAssertTrue(lib.visibleCards(in: a.id).isEmpty)
        XCTAssertEqual(lib.visibleCards(in: nil).map(\.id), [card.id])
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 30)
        XCTAssertNil(lib.cards[0].due)
        lib.cards[0].memo = "edited in Mastered"
        lib = try JSONDecoder().decode(MemoLibrary.self, from: JSONEncoder().encode(lib))
        lib.move([card.id], to: b.id, calendar: calendar)
        var expected = before
        expected.bookID = b.id
        expected.memo = "edited in Mastered"
        XCTAssertEqual(lib.cards, [expected])
        XCTAssertTrue(lib.visibleCards(in: nil).isEmpty)
        XCTAssertEqual(lib.visibleCards(in: b.id), [expected])
        XCTAssertTrue(lib.queue(at: day(3), calendar: calendar).cards.isEmpty)
        XCTAssertEqual(lib.queue(at: day(4), calendar: calendar).due, [expected])
        XCTAssertTrue(lib.grade(card.id, .known, at: day(4), calendar: calendar))
        XCTAssertEqual(lib.cards[0].due, day(7))
    }

    func testArchivedCardsStayOutOfEveryQueueAndLaterPass() throws {
        let book = Notebook(title: "Mixed")
        let cards = ["new", "already studied"].map { MemoCard(bookID: book.id, front: $0) }
        var lib = MemoLibrary(books: [book], cards: cards)
        XCTAssertTrue(lib.grade(cards[1].id, .known, at: day(0), calendar: calendar))
        let pass = try XCTUnwrap(lib.freeReview(at: day(1), calendar: calendar))
        let ids = Set(cards.map(\.id))
        lib.move(ids, to: nil)
        lib.plan.preset = .weekly
        lib.resetToday(at: day(0), calendar: calendar)
        for id in ids {
            lib.setStage(id, stageIndex: 1, at: day(0), calendar: calendar)
            XCTAssertFalse(lib.grade(id, .known, at: day(90), calendar: calendar))
            XCTAssertFalse(lib.grade(id, .known, mode: .free, at: day(90), calendar: calendar))
        }
        XCTAssertTrue(lib.cards.allSatisfy { $0.mastered && $0.stageDay(in: lib.plan) == 30 && $0.due == nil })
        let queue = lib.queue(at: day(90), calendar: calendar)
        XCTAssertTrue(queue.isComplete)
        XCTAssertTrue(queue.freeCards.isEmpty)
        XCTAssertNil(pass.nextPass(in: lib, at: day(90), calendar: calendar))
        for filter in [StudyQueue.PracticeFilter.mixed, .newItems, .learnedItems] {
            XCTAssertNil(lib.freeReview(filter, at: day(90), calendar: calendar))
            XCTAssertNil(lib.freeReview(filter, in: book.id, at: day(90), calendar: calendar))
        }
    }

    func testRestoredNewAndOverdueCardsRespectBothCaps() {
        let book = Notebook(title: "Test")
        var lib = MemoLibrary(books: [book])
        lib.addText("new\n\nolder\n\nrecent", to: book.id)
        let ids = lib.cards.map(\.id)
        lib.setStage(ids[1], stageIndex: 1, at: day(0), calendar: calendar)
        lib.setStage(ids[2], stageIndex: 1, at: day(3), calendar: calendar)
        let before = lib.cards
        lib.move([ids[0], ids[1]], to: nil)
        lib.move([ids[0], ids[1]], to: book.id, calendar: calendar)
        XCTAssertEqual(lib.cards, before)
        lib.plan.newLimit = 0
        lib.plan.reviewLimit = 1
        let queue = lib.queue(at: day(10), calendar: calendar)
        XCTAssertTrue(queue.fresh.isEmpty)
        XCTAssertEqual(queue.due, [before[1]])
        lib.plan.newLimit = 1
        XCTAssertEqual(lib.queue(at: day(10), calendar: calendar).fresh, [before[0]])
    }

    func testSameDayMoveDoesNotDuplicateTaskOrDeleteArchivedCardsWithNotebook() {
        let a = Notebook(title: "A")
        let b = Notebook(title: "B")
        let card = MemoCard(bookID: a.id, front: "item")
        var lib = MemoLibrary(books: [a, b], cards: [card])
        XCTAssertTrue(lib.grade(card.id, .known, at: day(0), calendar: calendar))
        lib.markMastered(card.id)
        lib.deleteBook(a.id)
        XCTAssertEqual(lib.visibleCards(in: nil).map(\.id), [card.id])
        lib.move([card.id], to: UUID())
        XCTAssertTrue(lib.cards[0].mastered)
        lib.move([card.id], to: b.id)
        XCTAssertEqual(lib.queue(at: day(0), calendar: calendar).learned, 1)
        XCTAssertTrue(lib.queue(at: day(0), calendar: calendar).isComplete)
        XCTAssertEqual(lib.queue(at: day(1), calendar: calendar).due.map(\.id), [card.id])
    }

    func testMoveBackUsesTheSameMilestoneOnADifferentPlan() {
        let book = Notebook(title: "Test")
        let card = MemoCard(bookID: book.id, front: "example")
        var lib = MemoLibrary(books: [book], cards: [card])
        lib.setStage(card.id, stageIndex: 3, at: day(0), calendar: calendar)
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 4)
        lib.markMastered(card.id)
        lib.plan.preset = .weekly
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 30)
        lib.move([card.id], to: book.id, calendar: calendar)
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 4)
        XCTAssertEqual(lib.cards[0].step, 2)
        XCTAssertTrue(lib.queue(at: day(6), calendar: calendar).isComplete)
        XCTAssertTrue(lib.grade(card.id, .known, at: day(7), calendar: calendar))
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 30)
    }

    func testOldMasteredCardsWithNoStoredScheduleUseAvailableHistory() throws {
        let book = Notebook(title: "Legacy")
        var neverStudied = MemoCard(bookID: book.id, front: "first")
        neverStudied.mastered = true
        neverStudied.step = 6
        var previouslyStudied = MemoCard(bookID: book.id, front: "second")
        previouslyStudied.mastered = true
        previouslyStudied.started = day(0)
        previouslyStudied.step = 1
        let data = try JSONEncoder().encode(MemoLibrary(books: [book], cards: [neverStudied, previouslyStudied]))
        var lib = try JSONDecoder().decode(MemoLibrary.self, from: data)
        XCTAssertTrue(lib.cards.allSatisfy { $0.stageDay(in: lib.plan) == 30 })
        lib.move([neverStudied.id, previouslyStudied.id], to: book.id, calendar: calendar)
        let queue = lib.queue(at: day(2), calendar: calendar)
        XCTAssertEqual(queue.fresh.map(\.id), [neverStudied.id])
        XCTAssertEqual(queue.due.map(\.id), [previouslyStudied.id])
        XCTAssertEqual(queue.due.first?.due, day(2))
    }

    func testGraduatesAndOldArchivesWithoutBackupCanReturn() throws {
        let a = Notebook(title: "A")
        let b = Notebook(title: "B")
        let card = MemoCard(bookID: a.id, front: "item")
        var lib = MemoLibrary(books: [a, b], cards: [card])
        for d in [0] + lib.plan.days {
            XCTAssertTrue(lib.grade(card.id, .known, at: day(d), calendar: calendar))
        }
        let data = try JSONEncoder().encode(lib)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("suspended"))
        lib = try JSONDecoder().decode(MemoLibrary.self, from: data)
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 30)
        lib.move([card.id], to: b.id, calendar: calendar)
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 15)
        XCTAssertEqual(lib.cards[0].due, day(30))
        XCTAssertTrue(lib.queue(at: day(30), calendar: calendar).isComplete)
        XCTAssertEqual(lib.queue(at: day(31), calendar: calendar).due.map(\.id), [card.id])
        XCTAssertTrue(lib.grade(card.id, .known, at: day(31), calendar: calendar))
        XCTAssertTrue(lib.cards[0].mastered)
    }
}
