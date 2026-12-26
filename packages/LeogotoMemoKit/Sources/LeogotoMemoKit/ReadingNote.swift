import Foundation
import NaturalLanguage

public struct ReadingNote: Sendable {
    public let word: String
    public let text: String
    public let range: NSRange?

    public static func match(_ input: String, in article: String) -> [Self] {
        let separators = CharacterSet(charactersIn: "｜|")
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”"))
        var entries: [(String, String)] = []
        var seen = Set<String>()
        for part in input.components(separatedBy: separators) {
            let text = part.trimmingCharacters(in: trim)
            let word = text.prefix { $0.isLetter || "-’'".contains($0) }.lowercased()
            guard !word.isEmpty, seen.insert(word).inserted else { continue }
            entries.append((word, text))
        }
        guard !entries.isEmpty else { return [] }
        var first: [String: NSRange] = [:]
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = article
        let all = article.startIndex..<article.endIndex
        tagger.setLanguage(.english, range: all)
        let pattern = #"[\p{L}\p{N}_]+(?:[-’'][\p{L}\p{N}_]+)*"#
        let regex = try! NSRegularExpression(pattern: pattern)
        for hit in regex.matches(in: article, range: NSRange(all, in: article)) {
            guard let span = Range(hit.range, in: article) else { continue }
            let token = article[span].lowercased()
            func record(_ key: String) {
                if seen.contains(key), first[key] == nil { first[key] = hit.range }
            }
            record(token)
            if let lemma = tagger.tag(at: span.lowerBound, unit: .word, scheme: .lemma).0,
               !token.contains("-") {
                record(lemma.rawValue.lowercased())
            }
            // Regular plurals still work when the system lemma asset is unavailable.
            if token.hasSuffix("s"), !token.hasSuffix("ss"), token.count > 3 {
                record(String(token.dropLast()))
                if token.hasSuffix("ies") { record(String(token.dropLast(3)) + "y") }
                if ["ches","shes","xes","sses","zes"].contains(where: token.hasSuffix) {
                    record(String(token.dropLast(2)))
                }
            }
            if first.count == seen.count { break }
        }
        return entries.map { Self(word: $0.0, text: $0.1, range: first[$0.0]) }
            .sorted { ($0.range?.location ?? Int.max) < ($1.range?.location ?? Int.max) }
    }
}
