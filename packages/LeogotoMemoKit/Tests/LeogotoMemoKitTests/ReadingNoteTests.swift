import XCTest
import LeogotoMemoKit

final class ReadingNoteTests: XCTestCase {
    func testColonDelimitedPhrases() {
        let text = "High hopes. High agencies. 📖 Skills like High agency, across dimensions."
        for separator in [": ", "：", " ： "] {
            let input = "high agency" + separator + "高能动性"
            let notes = ReadingNote.annotations(input + "｜dimension：维度", in: text)
            XCTAssertEqual(notes.map(\.word), ["high agency", "dimension"])
            XCTAssertEqual(notes.first?.text, input)
            XCTAssertEqual(notes.compactMap(\.range), ["High agency", "dimensions"].map {
                (text as NSString).range(of: $0)
            })
        }
        XCTAssertNil(ReadingNote.match("high agency: 高能动性", in: "High hopes").first?.range)
    }

    func testHyphenatedComponents() {
        let text = "📖 prebootcamp. A three-month Bootcamp-style program. Another bootcamp."
        let input = "bootcamp: 训练营｜month：月｜style: 风格｜camp: 营地｜Bootcamp-style: 训练营式"
        let notes = ReadingNote.annotations(input, in: text)
        for target in ["Bootcamp", "month", "style", "Bootcamp-style"] {
            let note = notes.first { $0.word == target.lowercased() }
            XCTAssertEqual(note?.range, (text as NSString).range(of: target))
        }
        XCTAssertNil(notes.first { $0.word == "camp" }?.range)
        let alias = ReadingNote.annotations("[[bootcamp|bootcamps]] 训练营", in: text)
        XCTAssertEqual(alias.first?.range, (text as NSString).range(of: "Bootcamp"))
    }

    func testPhraseNotes() {
        let text = "Inner life. Inner Mongolian. 📖 INNER  Mongolia and Inner Mongolia. New York."
        let notes = ReadingNote.annotations("Inner Mongolia [mɑːŋˈɡoʊliə] 内蒙古 ｜ New York n. 纽约 | inner peace 内心平静", in: text)
        XCTAssertEqual(notes.map(\.word), ["inner mongolia", "new york", "inner peace"])
        XCTAssertEqual(notes.compactMap(\.range), ["INNER  Mongolia", "New York"].map { (text as NSString).range(of: $0) })
        XCTAssertNil(notes.last?.range)
    }

    func testSeparateMarginNotesForEachFirstOccurrence() {
        let text = "Human human. Meditation. Humanities humanities. Humanity humanity."
        let notes = ReadingNote.annotations("[[humanities|human|humanity]] n. 人性｜meditation n. 冥想｜book n. 书", in: text)
        XCTAssertEqual(notes.map(\.text), ["humanity n. 人性", "meditation n. 冥想", "humanity n. 人性", "humanity n. 人性", "book n. 书"])
        XCTAssertEqual(notes.compactMap(\.range), ["Human", "Meditation", "Humanities", "Humanity"].map {
            (text as NSString).range(of: $0)
        })
        XCTAssertNil(notes.last?.range)
    }

    func testGroupedNotes() {
        let text = "📖 Humanities humanities human human humanity humanity. Meditation."
        let input = "mindfulness [x] n. 正念 ｜ [[humanities|human|humanity]] [hjuːˈmænəti] n. 人类，人性 | meditation [x] n. 冥想 ｜"
        let notes = ReadingNote.match(input, in: text)
        XCTAssertEqual(notes.map(\.word), ["humanity", "meditation", "mindfulness"])
        XCTAssertEqual(notes.first?.text, "humanity [hjuːˈmænəti] n. 人类，人性")
        XCTAssertEqual(notes.first?.ranges, ["Humanities", " human ", "humanity"].map {
            let range = (text as NSString).range(of: $0)
            return $0 == " human " ? NSRange(location: range.location + 1, length: 5) : range
        })
        let partial = ReadingNote.match("[[humanities｜human｜humanity]] n. 人性", in: "Inhuman human human")
        XCTAssertEqual(partial.first?.ranges, [NSRange(location: 8, length: 5)])
    }

    func testFirstInflectionAndOrder() {
        let text = "📖 notebooks BOOKS books book. Meditation alleviates pain."
        let notes = ReadingNote.match(" allev n. ｜meditation [x] n. 冥想 | book n. 书 ｜ BOOK ｜alleviate v. 缓解｜", in: text)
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
