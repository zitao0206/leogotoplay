import Foundation

/// 展示层的格式化。只做数字和日期，不碰业务判断。
enum DropFormat {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.isAdaptive = true
        return formatter
    }()

    /// `1.2 GB`、`86 MB`、`412 B`。
    static func bytes(_ count: Int64) -> String {
        if count < 1024 { return "\(count) B" }
        return byteFormatter.string(fromByteCount: count)
    }

    /// 列表里的时间：今天 / 昨天 / 周几 / 具体日期。
    static func listTime(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = DropLanguageStore.shared.current.locale

        if calendar.isDateInToday(date) {
            formatter.dateFormat = "HH:mm"
            return "\(DropL("今天")) \(formatter.string(from: date))"
        }
        if calendar.isDateInYesterday(date) {
            formatter.dateFormat = "HH:mm"
            return "\(DropL("昨天")) \(formatter.string(from: date))"
        }
        let days = calendar.dateComponents([.day], from: date, to: now).day ?? 0
        if days >= 0 && days < 7 {
            formatter.dateFormat = DropLanguageStore.shared.current == .en ? "EEE HH:mm" : "EEEE HH:mm"
            return formatter.string(from: date)
        }
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: date)
    }


    /// 文件卡片副标题里的时间：`2026-12-16 · 18:54`。
    static func cardTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd · HH:mm"
        return formatter.string(from: date)
    }

    /// 检查器里的完整时间。
    static func detailTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = DropLanguageStore.shared.current.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// 菜单栏弹层里的短时间。
    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func path(_ relativePath: String) -> String {
        "/" + relativePath
    }
}
