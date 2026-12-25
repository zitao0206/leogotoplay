import Foundation
import NaturalLanguage

struct SpellingTargets {
    let words: [String]
    let ranges: [Range<Int>]

    init(_ text: String) {
        let chars = Array(text)
        let spans = chars.indices.split { !chars[$0].isASCII || !chars[$0].isLetter }
        ranges = spans.map { $0.startIndex..<$0.endIndex }
        words = spans.map { String(chars[$0.startIndex..<$0.endIndex]).lowercased() }
    }

    // A full transcription may contain insertions or omissions. Align matching
    // words first so one extra word doesn't mark the entire suffix as wrong.
    func mistakes(_ answer: String, mask: String?) -> [String] {
        let typed = Self(answer).words
        guard !typed.isEmpty, !words.isEmpty else { return [] }
        var expected = words
        if let mask {
            let chars = Array(mask)
            let blanks = words.indices.filter {
                ranges[$0].upperBound <= chars.count && chars[ranges[$0]].contains("_")
            }.map { words[$0] }
            if typed.count == blanks.count && typed.count < words.count {
                expected = blanks
            }
        }
        guard typed.count == expected.count || typed.count >= expected.count / 2,
              max(typed.count, expected.count) <= 2000 else { return [] }
        let missing = typed.difference(from: expected).removals.compactMap { change -> String? in
            if case let .remove(_, word, _) = change { return word }
            return nil
        }
        guard expected.count < words.count || missing.count <= expected.count / 2 else { return [] }
        return missing
    }

    func phraseSelection(memo: String) -> [Int] {
        let focus = priorities(memo)
        let marked = words.indices.filter { focus.contains(words[$0]) }
        if !marked.isEmpty { return Array(marked.prefix(words.count - 1)) }

        let helpers: Set<String> = ["get", "gets", "got", "getting", "take", "make", "give",
                                    "off", "up", "out", "down", "away", "over", "into", "back"]
        let content = words.indices.filter { !Self.weak.contains(words[$0]) && words[$0].count > 1 }
        let core = content.filter { !helpers.contains(words[$0]) }
        let pool = core.isEmpty ? content : core
        return [pool.max { words[$0].count < words[$1].count } ?? 0]
    }

    private func priorities(_ memo: String) -> Set<String> {
        var result = Set<String>()
        for block in memo.components(separatedBy: "\n\n") {
            let lines = block.split(whereSeparator: \.isNewline)
            let record = lines.first?.contains(" · ") == true
            let body = lines.dropFirst(record ? 1 : 0)
            for line in body {
                let note = line.trimmingCharacters(in: .whitespaces)
                if ["重点", "错词", "易错", "错误", "关键词", "×", "★", "focus:", "mistakes:"]
                    .contains(where: { note.lowercased().hasPrefix($0) }) {
                    result.formUnion(Self(note).words)
                } else if !record && !note.contains("**") && Self(note).words.count <= 4 {
                    result.formUnion(Self(note).words)
                }
                for match in note.matches(of: #/\*\*([^*]+)\*\*/#) {
                    result.formUnion(Self(String(match.1)).words)
                }
            }
            if record, !body.contains(where: { $0.hasPrefix("× ") }) {
                let answer = body.joined(separator: " ")
                if Self(answer).words.count >= max(3, words.count - 1) {
                    result.formUnion(mistakes(answer, mask: nil))
                }
            }
        }
        return result
    }

    private static let transitions = Set("""
        firstly secondly thirdly fourthly finally lastly first second third next then
        however therefore moreover furthermore consequently meanwhile nevertheless
        additionally alternatively similarly otherwise thus hence instead although
        whereas because despite nonetheless ultimately initially subsequently
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let weak = Set("""
        a an the at in on of to by from for with and or as but that this these those
        i we you he she it they my our your his her its their is are am was were be
        been being do does did has have had can could may might will would should must
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    func selections(text: String, memo: String) -> [[Int]] {
        let focus = priorities(memo)
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        let full = text.startIndex..<text.endIndex
        tagger.setLanguage(.english, range: full)
        var tags = [Int: NLTag]()
        var cursor = text.startIndex
        var offset = 0
        tagger.enumerateTags(in: full, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            offset += text.distance(from: cursor, to: range.lowerBound)
            cursor = range.lowerBound
            tags[offset] = tag
            return true
        }
        var fixed = [Int]()
        var links = [Int]()
        var mainVerbs = [Int]()
        let chars = Array(text)
        var needsVerb = true
        var seen = Set<String>()
        var verbs = [Int]()
        var content = [Int]()
        for i in words.indices {
            let word = words[i]
            if i > 0 && chars[ranges[i-1].upperBound..<ranges[i].lowerBound].contains(where: { ".!?\n".contains($0) }) {
                needsVerb = true
            }
            if focus.contains(word) {
                if seen.insert(word).inserted { fixed.append(i) }
                if tags[ranges[i].lowerBound] == .verb { needsVerb = false }
            } else if Self.transitions.contains(word) {
                if seen.insert(word).inserted { links.append(i) }
            } else if !Self.weak.contains(word) {
                switch tags[ranges[i].lowerBound] {
                case .verb:
                    if needsVerb { mainVerbs.append(i) } else { verbs.append(i) }
                    needsVerb = false
                case .noun, .adjective: content.append(i)
                default: break
                }
            }
        }
        fixed += links + mainVerbs
        let limit = max(1, words.count - 1)
        let count = min(limit, max((words.count + 4) / 5, fixed.count))
        let extras = content.isEmpty ? words.indices.filter { !Self.weak.contains(words[$0]) } : content
        return (0..<3).map { attempt in
            var selected = Array(fixed.prefix(limit))
            var used = Set(selected)
            let ranked = attempt == 0 ? extras.sorted { words[$0].count > words[$1].count } : extras.shuffled()
            let candidates = (attempt == 0 ? verbs : verbs.shuffled()) + ranked + Array(words.indices)
            for i in candidates {
                if selected.count >= count { break }
                if used.insert(i).inserted { selected.append(i) }
            }
            return selected
        }
    }
}

extension MemoCard {
    public func spellingMistakes(in answer: String, mask: String?) -> [String] {
        SpellingTargets(front).mistakes(answer, mask: mask)
    }
}
