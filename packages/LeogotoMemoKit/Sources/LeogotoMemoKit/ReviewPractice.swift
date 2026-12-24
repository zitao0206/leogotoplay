import Foundation

public enum ReviewMode: String, CaseIterable, Identifiable, Sendable {
    case card, zhEn, enZh, cloze, dictation, speaking, smart
    public var id: String { rawValue }

    public var enabled: Bool { self != .enZh && self != .speaking }

    /// D0 and new items start with recognition. Spread the remaining exercises
    /// over the active intervals, excluding the final (archived) milestone.
    public func resolved(for card: MemoCard, in plan: StudyPlan) -> Self {
        guard self == .smart else { return self }
        guard let step = card.stageIndex(in: plan), step > 0 else { return .card }
        let band = (step - 1) * 3 / max(1, plan.days.count - 1)
        if band == 0 { return .cloze }
        if band == 1 || card.practiceTranslation.isEmpty { return .dictation }
        return .zhEn
    }
}

extension MemoCard {
    /// Dictionary entries may contain the headword, IPA and an example on the
    /// reverse. Do not expose the target in a spelling/translation prompt.
    public var practiceTranslation: String {
        let target = front.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = back.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !text.isEmpty else { return text }
        if kind == .word, let range = text.range(of: target, options: [.anchored, .caseInsensitive]),
           range.upperBound == text.endIndex || !text[range.upperBound].isLetter {
            let first = text[range.upperBound...].prefix { !$0.isNewline }
            return String(first)
                .replacingOccurrences(of: #"^\s*(?:\[[^]]*\]|/[^/]*/)?\s*[:：–—-]?\s*"#,
                                      with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard text.caseInsensitiveCompare(target) != .orderedSame else { return "" }
        return text.replacingOccurrences(of: target, with: "____", options: .caseInsensitive)
    }

    public mutating func prependRecord(_ text: String, title: String) {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        let previous = memo?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        memo = title + "\n" + note + (previous.isEmpty ? "" : "\n\n" + previous)
    }
}

/// The model can select only an existing mask. It cannot rewrite any of the
/// text, punctuation or paragraph breaks that the learner sees.
public struct SpellingExercise: Sendable {
    public let choices: [String]
    public let source: String
    private static let glue: Set<String> = Set("""
        a an the of to in on by for from as into over through with at between without about
        although though however unless since while until whether when because despite therefore
        that which who whose where if yet so but and or nor also than then both either neither
        moreover whereas instead thus consequently meanwhile otherwise nevertheless
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    public init(card: MemoCard) {
        source = card.front
        let chars = Array(card.front)
        var words: [Range<Int>] = []
        var i = 0
        while i < chars.count {
            guard chars[i].isASCII && chars[i].isLetter else { i += 1; continue }
            let start = i
            while i < chars.count, chars[i].isASCII && chars[i].isLetter { i += 1 }
            words.append(start..<i)
        }
        let partial = card.kind == .word || words.count <= 1
        let offsetSeed = Int.random(in: 0...max(1, chars.count))
        let connectors = Set(words.indices.filter { Self.glue.contains(String(chars[words[$0]]).lowercased()) })
        var variants = [String]()
        for attempt in 0..<6 {
            var masked = chars
            if partial {
                // Keep at least one visible letter per nontrivial word.
                let eligible = words.filter { $0.count > 1 }
                let pool = eligible.isEmpty ? words : eligible
                for word in pool.shuffled().prefix(max(1, (pool.count + 1) / 2)) {
                    let length = max(1, word.count / 2)
                    let start = word.lowerBound + (offsetSeed + attempt + word.lowerBound) % (word.count - length + 1)
                    for k in start..<(start + length) { masked[k] = "_" }
                }
            } else {
                // Select one word per roughly seven tokens. Mix content words
                // and connectors, distributing the blanks throughout an article.
                let groups = max(1, (words.count + 3) / 7)
                for group in 0..<groups {
                    let block = (group * words.count / groups)..<((group + 1) * words.count / groups)
                    let preferGlue = (attempt + group) % 3 == 1
                    let candidates = block.filter {
                        preferGlue ? connectors.contains($0) : !connectors.contains($0) && words[$0].count >= 4
                    }
                    guard let pick = candidates.randomElement() ?? block.randomElement() else { continue }
                    for k in words[pick] { masked[k] = "_" }
                }
            }
            let variant = String(masked)
            if !variants.contains(variant) { variants.append(variant) }
            if variants.count == 3 { break }
        }
        choices = variants.shuffled()
    }

    public var fallback: String { choices.first ?? source }

    public func selected(by response: String) -> String? {
        let answer = response.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let i = ["A", "B", "C"].firstIndex(of: answer), choices.indices.contains(i) else { return nil }
        return choices[i]
    }
}
