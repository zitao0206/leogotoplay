import Combine
import Foundation
import StoreKit

public protocol TipConfiguration {
    static var productIDs: [String] { get }
    static var cachePrefix: String { get }
}

/// Each consuming product provides its own consumable IDs and price cache.
@MainActor
public final class TipStore<Configuration: TipConfiguration>: ObservableObject {
    public static var productIDs: [String] { Configuration.productIDs }

    @Published public private(set) var products: [Product] = []
    @Published public private(set) var isLoading = false
    /// 商品拿不到（离线、未配置、商店不可用）时为真，界面退回占位样式。
    @Published public private(set) var isUnavailable = false
    /// 上次成功取到的价格（按商品 ID），离线 / 冷启动时先顶上，避免整页空着。
    @Published public private(set) var cachedPrices: [String: String] = TipStore<Configuration>.readCachedPrices()
    @Published public private(set) var purchasingID: String?
    @Published public var thanked = false
    @Published public var failed = false
    /// 点了一个当前拿不到商品的档位时为真，界面提示「赞赏暂未开放」。
    @Published public var unavailable = false

    private var updatesTask: Task<Void, Never>?
    private var didLoad = false

    // MARK: 价格缓存

    private static var priceCacheKey: String { Configuration.cachePrefix + ".tips.prices.v1" }
    private static var priceCountryKey: String { Configuration.cachePrefix + ".tips.prices.country.v1" }

    /// 还没拿过任何价格的档位，用与 App Store Connect 一致的美元档位维持版式。
    static var placeholderPrices: [String] { ["US$0.99", "US$1.99", "US$4.99", "US$9.99", "US$19.99"] }

    private static func readCachedPrices() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: priceCacheKey) as? [String: String] ?? [:]
    }

    /// 5 个档位的展示数据：优先真实商品 → 本地缓存价格 → 内置占位价。
    public var tiers: [TipTier] {
        Self.productIDs.enumerated().map { index, id in
            if let product = products.first(where: { $0.id == id }) {
                return TipTier(id: id, priceText: product.displayPrice, isLive: true)
            }
            if let cached = cachedPrices[id] {
                return TipTier(id: id, priceText: cached, isLive: false)
            }
            return TipTier(id: id, priceText: Self.placeholderPrices.indices.contains(index) ? Self.placeholderPrices[index] : "—", isLive: false)
        }
    }

    /// 价格落盘：换了商店地区就整份作废，避免拿旧币种的价格误导用户。
    private func rememberPrices(_ fetched: [Product], country: String?) {
        var map: [String: String] = [:]
        for product in fetched { map[product.id] = product.displayPrice }
        guard !map.isEmpty else { return }
        let stored = UserDefaults.standard.string(forKey: Self.priceCountryKey)
        let merged = (country != nil && stored != nil && country != stored) ? map : map.merging(cachedPrices) { new, _ in new }
        cachedPrices = merged
        UserDefaults.standard.set(merged, forKey: Self.priceCacheKey)
        if let country { UserDefaults.standard.set(country, forKey: Self.priceCountryKey) }
    }

    public init() {}

    deinit { updatesTask?.cancel() }

    /// 载入商品并开始监听交易更新；重复调用没有副作用。
    public func start() async {
        if updatesTask == nil {
            updatesTask = Task { [weak self] in
                for await update in Transaction.updates {
                    await self?.finishIfVerified(update)
                }
            }
        }
        guard !didLoad else { return }
        await load()
    }

    /// 商品是否已全部就绪（App Store Connect 个别商品生效较慢，允许下次再补拉）。
    public var isComplete: Bool { products.count == Self.productIDs.count }

    /// 商品请求的超时上限：商店不可达时不要让整页一直停在加载态。
    private static var loadTimeout: UInt64 { 6_000_000_000 }

    public func load() async {
        guard !isLoading else { return }
        // 已全部就绪则不再请求；个别商品缺位时允许静默补拉。
        if isComplete { return }
        let silent = !products.isEmpty
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }
        do {
            let fetched = try await Self.fetchProducts()
            products = Self.sorted(fetched)
            if !products.isEmpty {
                rememberPrices(products, country: await Self.currentStorefrontCountry())
            }
            isUnavailable = products.isEmpty
            didLoad = !products.isEmpty
        } catch {
            isUnavailable = products.isEmpty
            didLoad = false
        }
    }

    private static func currentStorefrontCountry() async -> String? {
        await Storefront.current?.countryCode
    }

    /// 按 ID 打赏：商品还没拉到就先补拉一次，仍拿不到再交给界面提示。
    public func purchase(id: String) async {
        if let product = products.first(where: { $0.id == id }) {
            await purchase(product)
            return
        }
        guard !isLoading else { return }
        await load()
        guard let product = products.first(where: { $0.id == id }) else {
            unavailable = true
            return
        }
        await purchase(product)
    }

    private static func fetchProducts() async throws -> [Product] {
        let ids = productIDs
        let timeout = loadTimeout
        return try await withThrowingTaskGroup(of: [Product].self) { group in
            group.addTask { try await Product.products(for: ids) }
            group.addTask {
                try await Task.sleep(nanoseconds: timeout)
                throw CancellationError()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return [] }
            return first
        }
    }

    /// 发起一次打赏。消耗型商品允许重复购买，成功后必须 finish。
    public func purchase(_ product: Product) async {
        guard Self.productIDs.contains(product.id), purchasingID == nil else { return }
        purchasingID = product.id
        defer { purchasingID = nil }

        guard let result = try? await product.purchase() else {
            failed = true
            return
        }

        switch result {
        case .success(let verification):
            await finishIfVerified(verification)
            if case .verified = verification {
                thanked = true
            } else {
                failed = true
            }
        case .pending, .userCancelled:
            break
        @unknown default:
            break
        }
    }

    private func finishIfVerified(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result, Self.productIDs.contains(transaction.productID) else { return }
        await transaction.finish()
    }

    private static func sorted(_ products: [Product]) -> [Product] {
        productIDs.compactMap { id in products.first { $0.id == id } }
    }
}

/// 打赏页单个档位的展示数据（可能来自真实商品、缓存或内置占位价）。
public struct TipTier: Identifiable, Equatable, Sendable {
    public let id: String
    public let priceText: String
    /// 是否已经拿到真实商品（只有真实商品可以直接购买）。
    public let isLive: Bool

    public init(id: String, priceText: String, isLive: Bool) {
        self.id = id
        self.priceText = priceText
        self.isLive = isLive
    }
}
