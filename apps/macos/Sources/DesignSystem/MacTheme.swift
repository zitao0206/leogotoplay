import SwiftUI
import LeogotoPlayCore

/// 列表/统计里共用的大小格式化：自己算，不用 `ByteCountFormatter`。
/// 原因有两条：一是它每次新建都有开销，列表逐行创建会明显卡；
/// 二是它的数字格式跟着系统区域走，中文界面配瑞典系统会显示成「873,6 MB」。
/// 这里统一按「小数点 + 空格 + 单位」，中英德法西五种界面下读起来都一致。
private enum MacByteFormatter {
    static func text(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        let value = Double(bytes)
        let units: [(Double, String)] = [
            (1_000_000_000, "GB"),
            (1_000_000, "MB"),
            (1_000, "KB")
        ]
        for (scale, unit) in units where value >= scale {
            let number = value / scale
            let digits = number < 10 ? 1 : (number < 100 ? 1 : 0)
            return String(format: "%.\(digits)f %@", number, unit)
        }
        return String(format: "%.0f B", value)
    }
}

/// macOS 端设计系统：与 iOS 共用一套品牌色与圆角，但控件形态按桌面习惯调整。
enum MacTheme {
    static let accent = Color(hex: 0xFF5C3D)
    static let accentSecondary = Color(hex: 0xFF9A6B)
    static let accentGradient = LinearGradient(
        colors: [Color(hex: 0xFF5C3D), Color(hex: 0xFF8A4B)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    // V2.0：Cut 页的深色淡红底（页面底色 / 卡片 / 卡片描边），和 App 的暖色强调色配成一套
    static let canvas = Color(hex: 0x0F0F11)
    static let surface = Color(hex: 0x1A1B20)
    static let surfaceElevated = Color(hex: 0x212228)
    static let inkStroke = Color.white.opacity(0.07)
    static let inkGradient = LinearGradient(
        colors: [Color(hex: 0x1A1B20), Color(hex: 0x2A1C17)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let sidebarWidth: CGFloat = 208
    static let cardRadius: CGFloat = 12
    static let pagePadding: CGFloat = 24
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex & 0xFF0000) >> 16) / 255
        let g = Double((hex & 0x00FF00) >> 8) / 255
        let b = Double(hex & 0x0000FF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

extension Double {
    /// 秒 -> 带小数的短时长：6.7 秒 / 2 分 13 秒
    var shortDuration: String {
        guard isFinite, self >= 0 else { return T("0 秒") }
        if self < 60 { return String(format: T("%.1f 秒"), self) }
        let total = Int(rounded())
        let m = total / 60
        let s = total % 60
        return s == 0 ? T("{1} 分钟", m) : T("{1} 分 {2} 秒", m, s)
    }

    /// 秒 -> "01:23" / "1:02:03"
    var timecode: String {
        guard isFinite, self >= 0 else { return "00:00" }
        let total = Int(rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    /// 统计卡 / 列表统一使用的完整时长，固定 hh:mm:ss；小时位是最小两位，超过 99 小时会自然变宽。
    var listTimecode: String {
        guard isFinite, self >= 0 else { return "00:00:00" }
        let total = Int(rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}

extension Int64 {
    var fileSizeText: String {
        guard self > 0 else { return "0 KB" }
        return MacByteFormatter.text(self)
    }
}
