import Foundation

public struct MemoRepository: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() throws -> MemoLibrary {
        guard FileManager.default.fileExists(atPath: url.path) else { return .sample() }
        return try JSONDecoder().decode(MemoLibrary.self, from: Data(contentsOf: url))
    }

    public func save(_ library: MemoLibrary) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(library).write(to: url, options: .atomic)
    }
}

extension MemoLibrary {
    public static func sample(at now: Date = Date(), calendar: Calendar = .current) -> MemoLibrary {
        let words = Notebook(title: "核心单词词组", note: "单词 · 词组 · 搭配")
        let speech = Notebook(title: "口语句子", note: "场景句子 · 中英对照")
        let reading = Notebook(title: "精读段落", note: "短文 · 提纲要点")
        var deck = MemoLibrary(books: [words, speech, reading])
        for index in deck.books.indices { deck.books[index].sampleTitle = true }
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        func sample(_ book: Notebook, _ front: String, _ back: String, _ status: Int) {
            var card = MemoCard(bookID: book.id, front: front, back: back,
                                kind: book == words ? .word : (book == speech ? .sentence : .paragraph))
            if status != 0 {
                card.started = yesterday
                card.lastReview = yesterday
                card.mastered = status == 2
                card.recall = card.mastered ? .known : .unsure
                card.due = card.mastered ? nil : today
            }
            deck.cards.append(card)
        }
        sample(words, "ambiguity", "歧义；含糊不清", 1)
        sample(words, "coherent", "连贯的；条理清晰的", 1)
        sample(words, "inherent", "固有的；内在的", 1)
        sample(speech, "I'm looking for a place to rent near campus for about a year.", "我想在校园附近租一套房子，住大约一年。", 1)
        sample(reading, "A Morning Walk in the City\n\nEvery morning before work, she walks along the river. The air is cool and the streets are still quiet. The walk gives her time to plan the day and clear her head before the meetings begin.", "每天早上上班前，她都会沿河走一段。空气清凉，街道还很安静。这段步行让她有时间规划一天的安排，在会议开始前理清思绪。", 1)
        sample(words, "resilient", "有韧性的", 0)
        sample(words, "incentive", "激励；动机", 0)
        sample(speech, "Could you let me know when it's ready?", "准备好后可以告诉我吗？", 0)
        sample(speech, "I'll get back to you tomorrow.", "我明天再答复你。", 0)
        sample(speech, "How far is the station from here?", "车站离这里有多远？", 0)
        sample(reading, "The Last Train\n\nThe last train left at midnight. A single light was still on in the ticket office.", "末班车在午夜开走了，售票处还亮着一盏灯。", 0)
        sample(words, "ubiquitous", "无处不在的；普遍存在的", 2)
        sample(words, "alleviate", "减轻；缓解（痛苦、问题）", 2)
        sample(words, "feasible", "可行的；行得通的", 2)
        sample(words, "consensus", "共识", 2)
        return deck
    }
}
