import XCTest
import LeoAgent
@testable import LeogotoMemoKit

final class ReviewPracticeTests: XCTestCase {
    private let book = Notebook(title: "English")

    func testSpellingTargetsNotesAndPastErrors() {
        var card = MemoCard(bookID: book.id, front: "We protect vulnerable forests from fires.")
        card.memo = "复习 **vulnerable**\n错词：forests"
        card.prependRecord("We protect vulnerable forests from fiers.", title: "Today · Dictation · Record：")
        for choice in SpellingExercise(card: card).choices {
            XCTAssertFalse(choice.contains("vulnerable"))
            XCTAssertFalse(choice.contains("forests"))
            XCTAssertFalse(choice.contains("fires"))
        }
    }

    func testPhraseAndSingleWordDisplay() {
        for (source, expected) in [("get turned off", "get ___ off"), ("good", "g__d"),
                                   ("cat", "c_t"), ("it", "i_"), ("Good!", "G__d!")] {
            let card = MemoCard(bookID: book.id, front: source)
            let exercise = SpellingExercise(card: card)
            XCTAssertEqual(exercise.choices.map { SpellingExercise.displayMask($0, for: card) }, [expected])
        }
        let card = MemoCard(bookID: book.id, front: "get turned off")
        XCTAssertEqual(card.spellingMistakes(in: "turnd", mask: SpellingExercise(card: card).fallback), ["turned"])
    }

    func testShortPhraseUsesRecordedBlank() {
        var card = MemoCard(bookID: book.id, front: "take care of")
        card.prependRecord("cair\n× care", title: "Today · Spelling · Record：")
        XCTAssertTrue(SpellingExercise(card: card).choices.allSatisfy { $0.contains("____") })
    }

    func testReviewMistakesAlignBlanksAndTranscripts() {
        let card = MemoCard(bookID: book.id, front: "We protect forests from fires.")
        let mask = "We _______ forests from _____."
        XCTAssertEqual(card.spellingMistakes(in: "PROTECT fiers", mask: mask), ["fires"])
        XCTAssertEqual(card.spellingMistakes(in: "We protect from fires.", mask: mask), ["forests"])
        XCTAssertEqual(card.spellingMistakes(in: "We really protect forests from fires.", mask: nil), [])
        XCTAssertEqual(card.spellingMistakes(in: "学习笔记", mask: mask), [])
    }

    func testParagraphTargetsTransitionsAndVerbs() {
        let card = MemoCard(bookID: book.id, front: "Firstly, we collect the data.\nSecondly, we analyze the results.")
        let mask = SpellingExercise(card: card).fallback
        for word in ["Firstly", "Secondly", "collect", "analyze"] {
            XCTAssertFalse(mask.contains(word), mask)
        }
    }

    func testSmartUsesEachCardsProgress() {
        let plan = StudyPlan()
        var item = MemoCard(bookID: book.id, front: "apple", back: "苹果")
        XCTAssertEqual(ReviewMode.smart.resolved(for: item, in: plan), .card)
        let expected: [ReviewMode] = [.card, .cloze, .cloze, .dictation, .dictation, .zhEn]
        for (index, mode) in expected.enumerated() {
            item.applyStage(index, plan: plan)
            XCTAssertEqual(ReviewMode.smart.resolved(for: item, in: plan), mode)
            XCTAssertEqual(ReviewMode.cloze.resolved(for: item, in: plan), .cloze)
        }
        item.back = ""
        XCTAssertEqual(ReviewMode.smart.resolved(for: item, in: plan), .dictation)
        item.move(to: nil, plan: plan)
        XCTAssertNil(MemoLibrary(books: [book], cards: [item]).freeReview())
    }

    func testProgressOnCustomSchedule() {
        var plan = StudyPlan()
        plan.setDays([2, 5, 12, 60])
        var item = MemoCard(bookID: book.id, front: "river", back: "河流")
        let expected: [ReviewMode] = [.card, .cloze, .dictation, .zhEn]
        for (index, mode) in expected.enumerated() {
            item.applyStage(index, plan: plan)
            XCTAssertEqual(ReviewMode.smart.resolved(for: item, in: plan), mode)
        }
    }

    func testMaskNeverRewritesUnselectedText() {
        for text in ["it", "I", "take care of", "don't give up", "rain-coat",
                     "Although I felt tired, I continued to study.\nHowever, I went home early.",
                     String(repeating: "We learn because we care about our future. ", count: 80)] {
            let card = MemoCard(bookID: book.id, front: text)
            let exercise = SpellingExercise(card: card)
            for masked in exercise.choices {
                XCTAssertTrue(masked.contains("_"))
                if text.count > 1 { XCTAssertTrue(masked.contains(where: { $0.isLetter })) }
                XCTAssertEqual(text.count, masked.count)
                XCTAssertTrue(zip(text, masked).allSatisfy { $0 == $1 || ($1 == "_" && $0.isLetter) })
                if card.kind != .word {
                    for token in masked.split(whereSeparator: { !$0.isLetter && $0 != "_" }) {
                        XCTAssertTrue(!token.contains("_") || token.allSatisfy { $0 == "_" })
                    }
                }
            }
        }
    }

    func testDoesNotShowDictionaryAnswer() {
        let card = MemoCard(bookID: book.id, front: "apple", back: "Apple [ˈæpəl] n. 苹果\n- I eat an apple.")
        XCTAssertEqual(card.practiceTranslation, "n. 苹果")
        XCTAssertEqual(MemoCard(bookID: book.id, front: "lead", back: "领导，引导").practiceTranslation, "领导，引导")
    }

    func testRecordPreservesNotesAndProgress() {
        var card = MemoCard(bookID: book.id, front: "home")
        card.memo = "original"
        card.prependRecord(" ", title: "skip")
        XCTAssertEqual(card.memo, "original")
        card.prependRecord("first", title: "spelling")
        card.prependRecord("second", title: "dictation")
        XCTAssertEqual(card.memo, "dictation\nsecond\n\nspelling\nfirst\n\noriginal")
        XCTAssertNil(card.started)
    }

    func testAISelectsOnlyLocalAlternatives() async throws {
        struct Fake: TextAgent {
            let response: String
            func reply(instruction: String, input: String) async throws -> String {
                XCTAssertFalse(input.contains("PRIVATE"))
                return response
            }
        }
        var card = MemoCard(bookID: book.id, front: "ubiquitous", back: "PRIVATE")
        card.memo = "PRIVATE"
        let exercise = SpellingExercise(card: card)
        XCTAssertGreaterThan(exercise.choices.count, 1)
        let selected = try await MemoCoach(agent: Fake(response: " b\n")).spelling(exercise)
        XCTAssertEqual(selected, exercise.choices[1])
        let invalid = try await MemoCoach(agent: Fake(response: "invented text")).spelling(exercise)
        XCTAssertNil(invalid)
    }

    #if os(macOS)
    func testSpellingUsingLocalModel() async throws {
        guard let path = ProcessInfo.processInfo.environment["LEOMEMO_TEST_GGUF"] else {
            throw XCTSkip("Set LEOMEMO_TEST_GGUF for integration testing")
        }
        let model = ModelProfile(file: .init(url: URL(fileURLWithPath: path)))
        let coach = try MemoCoach(agent: model.client(key: ""))
        for text in ["ubiquitous", "take advantage of", "Although the train was late, we arrived on time."] {
            let exercise = SpellingExercise(card: MemoCard(bookID: book.id, front: text))
            let output = try await coach.spelling(exercise)
            print("Spelling output", text, output ?? "fallback")
            XCTAssertTrue(exercise.choices.contains(output ?? exercise.fallback))
        }
    }
    #endif
}
