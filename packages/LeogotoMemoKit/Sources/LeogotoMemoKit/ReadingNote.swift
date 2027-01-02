import Foundation
import NaturalLanguage

public struct ReadingNote: Sendable {
    public let word: String
    public let text: String
    public let ranges: [NSRange]
    public var range: NSRange? { ranges.first }

    /// Each distinct spelling gets its own margin annotation at its first occurrence.
    public static func annotations(_ input: String, in article: String) -> [Self] {
        match(input, in: article).flatMap { note -> [Self] in
            guard !note.ranges.isEmpty else { return [note] }
            return note.ranges.map { Self(word: note.word, text: note.text, ranges: [$0]) }
        }.sorted { ($0.range?.location ?? Int.max) < ($1.range?.location ?? Int.max) }
    }

    public static func match(_ input: String, in article: String) -> [Self] {
        let separators = CharacterSet(charactersIn: "｜|")
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”"))
        // Consume complete alias groups before treating either pipe as a note separator.
        let patternForItems = #"(?:(?:\[\[[^\[\]]+\]\])|[^｜|\[]|\[(?!\[))+"#
        let items = try! NSRegularExpression(pattern: patternForItems)
        // A colon, pronunciation, Chinese gloss or abbreviated part of speech ends the headword.
        let head = #"^[A-Za-z]+(?:[-’'][A-Za-z]+)*(?:\s+[A-Za-z]+(?:[-’'][A-Za-z]+)*)*(?=\s*(?:[:：]|\[|【|/|\p{Han}|[A-Za-z]+\.|$))"#
        var entries: [(word: String, text: String, aliases: Set<String>)] = []
        var seen = Set<String>()
        for match in items.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let span = Range(match.range, in: input) else { continue }
            let text = input[span].trimmingCharacters(in: trim.union(CharacterSet(charactersIn: "\\")))
            if text.hasPrefix("[["), let close = text.range(of: "]]") {
                let names = text[..<close.lowerBound].dropFirst(2).components(separatedBy: separators)
                    .map { $0.trimmingCharacters(in: trim) }.filter { !$0.isEmpty }
                guard let display = names.last, seen.insert(display.lowercased()).inserted else { continue }
                entries.append((display.lowercased(), display + text[close.upperBound...], Set(names.map { $0.lowercased() })))
            } else {
                let word = text.range(of: head, options: .regularExpression).map { text[$0].lowercased() }
                    ?? text.prefix { $0.isLetter || "-’'".contains($0) }.lowercased()
                guard !word.isEmpty, seen.insert(word).inserted else { continue }
                entries.append((word, text, []))
            }
        }
        guard !entries.isEmpty else { return [] }
        let aliases = Set(entries.flatMap(\.aliases))
        let ordinary = Set(entries.filter { $0.aliases.isEmpty }.map(\.word))
        var exact: [String: NSRange] = [:]
        var first: [String: NSRange] = [:]
        for key in aliases.union(ordinary) where key.contains(where: \.isWhitespace) {
            let phrase = key.split(whereSeparator: \.isWhitespace)
                .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s+"#)
            let pattern = #"(?<![\p{L}\p{N}_-])"# + phrase + #"(?![\p{L}\p{N}_-])"#
            if let span = article.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let range = NSRange(span, in: article)
                if aliases.contains(key) { exact[key] = range }
                if ordinary.contains(key) { first[key] = range }
            }
        }
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = article
        let all = article.startIndex..<article.endIndex
        tagger.setLanguage(.english, range: all)
        let pattern = #"[\p{L}\p{N}_]+(?:[-’'][\p{L}\p{N}_]+)*"#
        let regex = try! NSRegularExpression(pattern: pattern)
        for hit in regex.matches(in: article, range: NSRange(all, in: article)) {
            guard let span = Range(hit.range, in: article) else { continue }
            let token = article[span].lowercased()
            // Keep the compound's own match and anchor each component to its original UTF-16 span.
            if token.contains("-") {
                for part in article[span].split(separator: "-") {
                    let key = part.lowercased()
                    let range = NSRange(part.startIndex..<part.endIndex, in: article)
                    if ordinary.contains(key), first[key] == nil { first[key] = range }
                    if aliases.contains(key), exact[key] == nil { exact[key] = range }
                }
            }
            func record(_ key: String) {
                if ordinary.contains(key), first[key] == nil { first[key] = hit.range }
            }
            // An explicit plural must not consume the singular's first occurrence.
            if aliases.contains(token), exact[token] == nil { exact[token] = hit.range }
            if first.count == ordinary.count {
                if exact.count == aliases.count { break }
                continue
            }
            record(token)
            if let lemma = tagger.tag(at: span.lowerBound, unit: .word, scheme: .lemma).0,
               !token.contains("-") {
                record(lemma.rawValue.lowercased())
            }
            // NLTagger can return the surface form even for an irregular past tense.
            if token == "went" { record("go") }
            // Regular plurals still work when the system lemma asset is unavailable.
            if token.hasSuffix("s"), !token.hasSuffix("ss"), token.count > 3 {
                record(String(token.dropLast()))
                if token.hasSuffix("ies") { record(String(token.dropLast(3)) + "y") }
                if ["ches","shes","xes","sses","zes"].contains(where: token.hasSuffix) {
                    record(String(token.dropLast(2)))
                }
            }

        }
        return entries.map { entry in
            let hits = entry.aliases.isEmpty ? [first[entry.word]].compactMap { $0 }
                : entry.aliases.compactMap { exact[$0] }.sorted { $0.location < $1.location }
            return Self(word: entry.word, text: entry.text, ranges: hits)
        }
            .sorted { ($0.range?.location ?? Int.max) < ($1.range?.location ?? Int.max) }
    }
}
