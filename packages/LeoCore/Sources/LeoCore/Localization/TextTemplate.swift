import Foundation

/// 文案模板工具（两端共用）。
///
/// 之前 iOS 的 `iosFill` / `iosSingularize` 与 macOS 的 `macFill` / `macSingularize`
/// 是两份逐字复制的实现，改一处就得记得改另一处；V6.5.1 收敛到这里。
public enum TextTemplate {
    /// 把 `"…{1}…{2}"` 里的占位符替换成实参。
    /// 下标从 1 开始，越界或格式非法时原样保留，避免崩溃。
    public static func fill(_ template: String, _ args: [Any]) -> String {
        guard !args.isEmpty, template.contains("{") else { return template }
        var result = ""
        var index = template.startIndex
        while let open = template[index...].firstIndex(of: "{") {
            let afterOpen = template.index(after: open)
            guard afterOpen < template.endIndex, template[afterOpen].isNumber else {
                result += template[index..<open]
                result.append("{")
                index = afterOpen
                continue
            }
            var digits = ""
            var cursor = afterOpen
            while cursor < template.endIndex, template[cursor].isNumber {
                digits.append(template[cursor])
                cursor = template.index(after: cursor)
            }
            guard cursor < template.endIndex, template[cursor] == "}", let n = Int(digits),
                  n >= 1, n <= args.count else {
                result += template[index..<open]
                result.append("{")
                index = afterOpen
                continue
            }
            result += template[index..<open]
            result += argText(args[n - 1])
            index = template.index(after: cursor)
        }
        result += template[index...]
        return result
    }

    private static func argText(_ value: Any) -> String {
        if let s = value as? String { return s }
        if let i = value as? Int { return String(i) }
        if let i = value as? Int64 { return String(i) }
        if let d = value as? Double { return String(format: "%g", d) }
        return String(describing: value)
    }

    /// 英文里 "1 videos" 很扎眼，统一改成单数；其它语言不处理。
    public static func singularizeEnglish(_ text: String) -> String {
        guard text.contains("1 ") else { return text }
        var out = text
        for (plural, singular) in englishPlurals {
            // 只处理独立的 “1 videos”，不要误伤 “21 videos”。
            out = out.replacingOccurrences(
                of: "(?<![0-9])1 \(plural)\\b",
                with: "1 \(singular)",
                options: .regularExpression
            )
        }
        return out
    }

    private static let englishPlurals: [(String, String)] = [
        ("videos", "video"), ("folders", "folder"), ("parts", "part"), ("images", "image"),
        ("clips", "clip"), ("projects", "project"), ("results", "result"), ("people", "person"),
        ("files", "file"), ("items", "item"), ("lines", "line"), ("faces", "face")
    ]
}
