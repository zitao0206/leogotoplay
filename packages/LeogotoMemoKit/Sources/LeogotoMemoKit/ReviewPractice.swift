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
    public init(card: MemoCard) {
        source = card.front
        let chars = Array(card.front)
        let targets = SpellingTargets(card.front)
        let words = targets.ranges
        let memo = card.memo ?? ""
        var variants = [String]()
        if words.count == 1, let word = words.first {
            // Center the gap and keep both ends visible whenever possible.
            let width = max(1, word.count / 2)
            for length in (word.count <= 4 ? [width] : [width, width + 1, width - 1]) where length > 0 && length <= max(1, word.count - 2) {
                var masked = chars
                let start = word.lowerBound + (word.count - length + 1) / 2
                for k in start..<(start + length) { masked[k] = "_" }
                variants.append(String(masked))
            }
        } else if words.count > 1 {
            let selections = card.kind == .word
                ? [targets.phraseSelection(memo: memo)]
                : targets.selections(text: source, memo: memo)
            for selection in selections {
                var masked = chars
                for pick in selection {
                    for k in words[pick] { masked[k] = "_" }
                }
                let variant = String(masked)
                if !variants.contains(variant) { variants.append(variant) }
            }
        }
        choices = variants
    }

    // Keep the original offsets for grading, but hide phrase answer lengths on screen.
    public static func displayMask(_ mask: String, for card: MemoCard) -> String {
        guard card.kind == .word, SpellingTargets(card.front).words.count > 1 else { return mask }
        return mask.replacingOccurrences(of: "_+", with: "___", options: .regularExpression)
    }

    public var fallback: String { choices.first ?? source }

    public func selected(by response: String) -> String? {
        let answer = response.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let i = ["A", "B", "C"].firstIndex(of: answer), choices.indices.contains(i) else { return nil }
        return choices[i]
    }
}
