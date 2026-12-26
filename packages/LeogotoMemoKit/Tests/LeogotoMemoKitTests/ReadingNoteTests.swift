import XCTest
import LeogotoMemoKit

final class ReadingNoteTests: XCTestCase {
    func testFirstInflectionAndOrder() {
        let text = "📖 notebooks BOOKS books book. Meditation alleviates pain."
        let notes = ReadingNote.match(" allev i ｜meditation [x] n. 冥想 | book n. 书 ｜ BOOK ｜alleviate v. 缓解｜", in: text)
        XCTAssertEqual(notes.map(\.word), ["book","meditation","alleviate","allev"])
        XCTAssertEqual(notes.first?.range, (text as NSString).range(of: "BOOKS"))
        XCTAssertEqual(notes.last?.range, nil)
    }
    func testVerbAndRepeatedNotes() {
        let text = "She went to the library. We go there often."
        let notes = ReadingNote.match("go v. 去｜go v. 去｜book n. 书", in: text)
        XCTAssertEqual(notes.count, 2)
        XCTAssertEqual(notes.first?.range, (text as NSString).range(of: "went"))
        XCTAssertNil(notes.last?.range)
    }

    func testStorage() throws {
        var card = MemoCard(bookID: UUID(), front: "Books", kind: .paragraph)
        let encoder = JSONEncoder()
        let old = try encoder.encode(card)
        XCTAssertNil(try JSONDecoder().decode(MemoCard.self, from: old).readingNotes)
        card.readingNotes = "book [bʊk] n. 书"
        XCTAssertEqual(try JSONDecoder().decode(MemoCard.self, from: encoder.encode(card)), card)
    }
}
