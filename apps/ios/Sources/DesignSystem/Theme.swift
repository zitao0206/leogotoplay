import SwiftUI
import UIKit
import LeogotoPlayCore

/// 设计系统：颜色、圆角、间距、卡片样式。
enum Theme {
    static let accent = Color(hex: 0xFF5C3D)
    static let accentSecondary = Color(hex: 0xFF9A6B)
    static let accentGradient = LinearGradient(
        colors: [Color(hex: 0xFF5C3D), Color(hex: 0xFF8A4B)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    /// 浅色品牌渐变：给白卡叠一层从主色到浅橙的淡色晕染，亮/暗色模式都成立。
    static let accentSoftGradient = LinearGradient(
        colors: [accent.opacity(0.18), accentSecondary.opacity(0.04)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    /// Library 主行动按钮：暗红渐变，和全局橙色主色区分开。
    static let darkRedGradient = LinearGradient(
        colors: [Color(hex: 0x7A1616), Color(hex: 0xA32B24)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let darkGradient = LinearGradient(
        colors: [Color(hex: 0x1B1C21), Color(hex: 0x2B2320)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // V6.7.19：跟 Mac 端一致的黑色系 —— 页面底 / 卡片 / 浮起卡片 / 细描边
    static let canvas = Color(hex: 0x0F0F11)
    static let surface = Color(hex: 0x1A1B20)
    static let surfaceElevated = Color(hex: 0x212228)
    static let inkStroke = Color.white.opacity(0.07)
    /// V6.14：系统 .searchable 搜索框默认是亮一档的深灰（≈#2C2C2E），在纯黑页面上偏跳；
    /// 压到跟卡片同层级，只留极淡的一层区分。单独留 token，方便继续微调明暗。
    static let searchField = Color(hex: 0x1A1B20)

    static let cardRadius: CGFloat = 18
    static let pagePadding: CGFloat = 20

    /// 导航栏 / Form / List 的系统底色也拉齐到 Mac 的炭黑，避免深灰分层。
    static func configureUIKitAppearance() {
        let canvasColor = UIColor(canvas)
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = canvasColor
        nav.shadowColor = UIColor.white.withAlphaComponent(0.06)
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UITableView.appearance().backgroundColor = canvasColor
        UICollectionView.appearance().backgroundColor = canvasColor
        // V6.14：Library 首页 .searchable 的搜索胶囊默认比页面亮一大截。
        // UISearchTextField 是 UISearchBar 里的输入框，只能用 containment appearance 改背景色；
        // tintColor 顺手锁白，保证光标 / 清除按钮在暗底上仍看得见。
        UISearchTextField.appearance(whenContainedInInstancesOf: [UISearchBar.self])
            .backgroundColor = UIColor(searchField)
        UISearchBar.appearance().tintColor = .white
    }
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
}

extension Double {
    /// 列表展示用的完整时长，固定 hh:mm:ss，例如「00:03:04」。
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
    /// 列表展示用的大小，固定一位小数，例如「1.8 MB」「94.1 MB」。
    var fileSizeText: String {
        guard self > 0 else { return "0 KB" }
        let bytes = Double(self)
        if self >= 1_000_000_000 {
            return String(format: "%.1f GB", bytes / 1_000_000_000)
        }
        if self >= 1_000_000 {
            return String(format: "%.1f MB", bytes / 1_000_000)
        }
        if self >= 1_000 {
            return String(format: "%.1f KB", bytes / 1_000)
        }
        return "\(self) B"
    }
}

extension Date {
    /// 列表展示用的添加日期，例如「2026-11-22」。格式化器在 Core 里缓存，列表滚动不再逐行新建。
    var dateText: String { DateText.ymd(self) }
}
