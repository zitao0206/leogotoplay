import SwiftUI

/// 导出弹框当前停在哪一步。
/// 配置页和进度页共用一个 `.sheet` 窗口，只切内容不换窗口 —— 两个 sheet 抢窗口会丢页面。
enum MacExportPhase: Equatable {
    case config
    case progress
}
