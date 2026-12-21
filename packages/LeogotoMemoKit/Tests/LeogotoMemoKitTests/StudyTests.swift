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
        XCTAssertEqual(lib.cards.map(\.front), ["one", "two", "Title\nBody", "Other"])
        XCTAssertEqual(lib.cards[1].back, "2")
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
}
