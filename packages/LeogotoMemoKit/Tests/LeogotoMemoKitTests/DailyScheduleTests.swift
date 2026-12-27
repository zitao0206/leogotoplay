import XCTest
@testable import LeogotoMemoKit

final class DailyScheduleTests: XCTestCase {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return value
    }()

    private func day(_ offset: Int) -> Date {
        let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 27))!
        return calendar.date(byAdding: .day, value: offset, to: start)!
    }

    func testOldestDueFirstAcrossBooksAndUnselectedItemsStayUnchanged() throws {
        let books = ["Vocabulary", "Speaking", "Reading"].map { Notebook(title: $0) }
        let kinds = MemoCard.Kind.allCases
        // Newest first, including a future card and one due today. The overdue
        // cards span multiple stages so the priority cannot simply follow step.
        let candidates = (0..<31).map { i -> MemoCard in
            var card = MemoCard(bookID: books[i % 3].id, front: "Item \(i)", kind: kinds[i % 3])
            card.step = i % 4
            card.due = day(1 - i)
            card.started = day(1 - i - StudyPlan().days[card.step])
            return card
        }
        let fresh = books.flatMap { book in
            (0..<12).map { MemoCard(bookID: book.id, front: "New \($0)") }
        }
        var lib = MemoLibrary(books: books, cards: candidates + fresh)
        lib.plan.newLimit = 7
        lib.plan.reviewLimit = 20
        let before = lib
        let queue = lib.queue(at: day(0), calendar: calendar)
        XCTAssertEqual(queue.fresh.count, 7)
        XCTAssertEqual(Set(queue.fresh.prefix(3).map(\.bookID)), Set(books.map(\.id)))
        XCTAssertEqual(queue.due, Array(candidates.suffix(20).reversed()))
        XCTAssertEqual(lib, before)
        XCTAssertFalse(lib.grade(candidates[10].id, .known, at: day(0), calendar: calendar))
        for card in queue.cards.reversed() {
            XCTAssertTrue(lib.grade(card.id, .known, at: day(0), calendar: calendar))
        }
        let done = lib.queue(at: day(0), calendar: calendar)
        XCTAssertTrue(done.isComplete)
        XCTAssertEqual(done.reviewed, 20)
        XCTAssertEqual(done.learned, 7)
        let chosen = Set(queue.cards.map(\.id))
        XCTAssertEqual(done.completedCards.count, done.reviewed + done.learned)
        XCTAssertEqual(Set(done.completedCards.map(\.id)), chosen)
        XCTAssertEqual(lib.cards.filter { !chosen.contains($0.id) }, before.cards.filter { !chosen.contains($0.id) })

        let reloaded = try JSONDecoder().decode(MemoLibrary.self, from: JSONEncoder().encode(lib))
        XCTAssertEqual(reloaded.queue(at: day(0), calendar: calendar).progress, 1)
        let next = reloaded.queue(at: day(1), calendar: calendar)
        XCTAssertTrue(next.completedCards.isEmpty)
        XCTAssertEqual(Array(next.due.prefix(10)), Array(candidates[1...10].reversed()))
        XCTAssertEqual(next.fresh.count, 7)
    }

    func testLongBreakDoesNotAccumulateQuotasOrCompressReviewIntervals() throws {
        let book = Notebook(title: "Break")
        var lib = MemoLibrary(books: [book], cards: (1...20).map { MemoCard(bookID: book.id, front: "\($0)") })
        lib.plan.newLimit = 2
        lib.plan.reviewLimit = 1
        let first = lib.cards[0].id
        for card in lib.queue(at: day(0), calendar: calendar).fresh {
            XCTAssertTrue(lib.grade(card.id, .known, at: day(0), calendar: calendar))
        }
        XCTAssertTrue(lib.grade(first, .known, at: day(1), calendar: calendar))
        let beforeBreak = lib.cards
        let resumed = lib.queue(at: day(40), calendar: calendar)
        XCTAssertEqual(resumed.fresh.count, 2)
        XCTAssertEqual(resumed.due, [beforeBreak[1]])
        XCTAssertEqual(lib.cards, beforeBreak)
        XCTAssertTrue(lib.grade(beforeBreak[1].id, .known, at: day(40), calendar: calendar))
        XCTAssertTrue(lib.queue(at: day(40), calendar: calendar).due.isEmpty)
        XCTAssertEqual(lib.cards[0], beforeBreak[0])

        // The original D2 milestone was due on day 2. After completing it on
        // day 41, the next gap is D4 - D2, followed by D7 - D4.
        XCTAssertEqual(lib.queue(at: day(41), calendar: calendar).due.first?.id, first)
        XCTAssertTrue(lib.grade(first, .known, at: day(41), calendar: calendar))
        XCTAssertEqual(lib.cards[0].started, day(0))
        XCTAssertEqual(lib.cards[0].stageDay(in: lib.plan), 2)
        XCTAssertEqual(lib.cards[0].due, day(43))
        XCTAssertFalse(lib.grade(first, .known, at: day(41), calendar: calendar))
        lib.plan.reviewLimit = 2
        XCTAssertTrue(lib.grade(first, .known, at: day(43), calendar: calendar))
        XCTAssertEqual(lib.cards[0].due, day(46))
    }

    func testCapsCanChangeMiddayAndFreeReviewContinuesBeyondBoth() throws {
        var lib = MemoLibrary.sample(at: day(0), calendar: calendar)
        lib.plan.newLimit = 3
        lib.plan.reviewLimit = 3
        func queue() -> StudyQueue { lib.queue(at: day(0), calendar: calendar) }
        let original = queue()
        for group in [original.fresh, original.due] {
            XCTAssertEqual(Set(group.map(\.kind)), Set(MemoCard.Kind.allCases))
            XCTAssertTrue(lib.grade(group[1].id, .known, at: day(0), calendar: calendar))
        }
        XCTAssertEqual(Set(queue().fresh.map(\.id)), [original.fresh[0].id, original.fresh[2].id])
        XCTAssertEqual(Set(queue().due.map(\.id)), [original.due[0].id, original.due[2].id])
        lib.plan.newLimit = 1
        lib.plan.reviewLimit = 1
        XCTAssertTrue(queue().isComplete)
        lib.plan.newLimit = 4
        lib.plan.reviewLimit = 2
        XCTAssertEqual(queue().fresh.count, 3)
        XCTAssertEqual(queue().due.count, 1)
        for card in queue().cards {
            XCTAssertTrue(lib.grade(card.id, .known, at: day(0), calendar: calendar))
        }
        let pass = try XCTUnwrap(lib.freeReview(at: day(0), calendar: calendar))
        XCTAssertEqual(Set(pass.cards.prefix(3).map(\.bookID)), Set(lib.books.map(\.id)))
        XCTAssertEqual(Set(pass.cards.map(\.id)), Set(lib.cards.filter { !$0.mastered }.map(\.id)))
        for card in pass.cards {
            guard let mode = pass.gradingMode(for: card.id) else { continue }
            XCTAssertEqual(mode, .free)
            XCTAssertTrue(lib.grade(card.id, .known, mode: mode, at: day(0), calendar: calendar))
        }
        XCTAssertEqual(queue().learned, 4)
        XCTAssertEqual(queue().reviewed, 2)
        XCTAssertEqual(queue().practiced, 5)
        let replay = try XCTUnwrap(pass.nextPass(in: lib, at: day(0), calendar: calendar))
        XCTAssertTrue(replay.cards.allSatisfy { replay.gradingMode(for: $0.id) == nil })
    }
}
