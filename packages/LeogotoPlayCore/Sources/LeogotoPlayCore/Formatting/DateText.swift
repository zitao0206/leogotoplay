import Foundation

/// 日期展示（两端共用）。
///
/// `DateFormatter` 创建成本高，列表每一行都 new 一个会拖慢滚动；
/// 这里集中缓存一份 `yyyy-MM-dd` 格式化器，供列表、订阅卡等处复用。
public enum DateText {
    private static let lock = NSLock()
    private static let ymdFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    public static func ymd(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return ymdFormatter.string(from: date)
    }
}
