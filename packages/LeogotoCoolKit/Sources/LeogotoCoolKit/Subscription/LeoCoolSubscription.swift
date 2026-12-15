import Foundation
import LeoCore

/// LeoCool 的订阅配置：商品、兜底价格和文案仍然属于 LeoCool 业务，
/// 通用 StoreKit 生命周期留在 `LeoCore`。
@MainActor
public enum LeoCoolSubscription {
    public static let shared = SubscriptionStore(configuration: .leoCool)
}

extension SubscriptionConfiguration {
    static let leoCool = SubscriptionConfiguration(
        productID: "com.leogotoplay.pro.yearly",
        fallbackPrice: "$6.99",
        manageURL: URL(string: "https://apps.apple.com/account/subscriptions"),
        messages: SubscriptionMessages(
            purchaseSuccess: "订阅已开启，感谢支持！",
            verificationFailed: "购买校验失败，请稍后在 App Store 账户里查看。",
            pending: "购买待处理，完成后会自动激活。",
            restoreSuccess: "已恢复购买",
            restoreEmpty: "没有找到可恢复的订阅",
            storeUnavailable: "暂时无法连接 App Store，请稍后再试。",
            storeUnavailablePrefix: "暂时无法连接 App Store：",
            restoreFailedPrefix: "恢复失败：",
            productMissing: "App Store 没有返回商品 {1}"
        )
    )
}
