import Foundation

/// 订阅引擎的可配置项。
///
/// `LeoCore` 只负责 StoreKit 生命周期和权益判断，不再知道任何具体 App 的商品 ID、
/// 价格或产品文案；各 App 用自己的配置创建 `SubscriptionStore`。
public struct SubscriptionConfiguration: Sendable {
    public var productID: String
    public var fallbackPrice: String
    public var manageURL: URL?
    public var messages: SubscriptionMessages
    /// Debug 启动参数：命中 `mockActiveArgument` 时模拟已订阅。
    public var mockActiveArgument: String
    /// Debug 启动参数：命中 `mockNoneArgument` 时模拟未订阅。
    public var mockNoneArgument: String

    public init(
        productID: String,
        fallbackPrice: String,
        manageURL: URL? = nil,
        messages: SubscriptionMessages = .english,
        mockActiveArgument: String = "-subMockActive",
        mockNoneArgument: String = "-subMockNone"
    ) {
        self.productID = productID
        self.fallbackPrice = fallbackPrice
        self.manageURL = manageURL
        self.messages = messages
        self.mockActiveArgument = mockActiveArgument
        self.mockNoneArgument = mockNoneArgument
    }
}

/// 订阅相关提示文案。各 App 可传本地化 key 或直接传译文。
public struct SubscriptionMessages: Sendable {
    public var purchaseSuccess: String
    public var verificationFailed: String
    public var pending: String
    public var restoreSuccess: String
    public var restoreEmpty: String
    public var storeUnavailable: String
    /// Debug 下拼接真实失败原因，例如 "暂时无法连接 App Store："
    public var storeUnavailablePrefix: String
    public var restoreFailedPrefix: String
    /// 支持 `{1}` 占位符，填入商品 ID。
    public var productMissing: String

    public init(
        purchaseSuccess: String,
        verificationFailed: String,
        pending: String,
        restoreSuccess: String,
        restoreEmpty: String,
        storeUnavailable: String,
        storeUnavailablePrefix: String,
        restoreFailedPrefix: String,
        productMissing: String
    ) {
        self.purchaseSuccess = purchaseSuccess
        self.verificationFailed = verificationFailed
        self.pending = pending
        self.restoreSuccess = restoreSuccess
        self.restoreEmpty = restoreEmpty
        self.storeUnavailable = storeUnavailable
        self.storeUnavailablePrefix = storeUnavailablePrefix
        self.restoreFailedPrefix = restoreFailedPrefix
        self.productMissing = productMissing
    }

    public static let english = SubscriptionMessages(
        purchaseSuccess: "Subscription is active. Thank you!",
        verificationFailed: "Purchase verification failed. Please check your App Store account later.",
        pending: "Purchase is pending and will activate when it completes.",
        restoreSuccess: "Purchase restored.",
        restoreEmpty: "No subscription found to restore.",
        storeUnavailable: "Unable to reach the App Store. Please try again later.",
        storeUnavailablePrefix: "Unable to reach the App Store: ",
        restoreFailedPrefix: "Restore failed: ",
        productMissing: "The App Store did not return product {1}."
    )
}
