import Combine
import Foundation
import StoreKit
import os

/// 打赏（消耗型内购）状态。
///
/// 商品 ID 与 App Store Connect 中 LeoDrop 的 5 个消耗型项目一一对应，
/// 金额一律使用 `Product.displayPrice`，不硬编码任何币种或数字。
@MainActor
public final class DropTipStore: ObservableObject {
    public static let shared = DropTipStore()

    /// 与 App Store Connect 中创建的产品 ID 保持一致。
    public static let productIDs = (1...5).map { "com.leogotodrop.tip.\($0)" }

    @Published public private(set) var products: [Product] = []
    @Published public private(set) var isLoading = false
    /// 商品拿不到（离线、未配置、商店不可用）时为真，界面退回占位样式。
    @Published public private(set) var isUnavailable = false
    @Published public private(set) var purchasingID: String?
    @Published public var thanked = false
    @Published public var failed = false

    private var updatesTask: Task<Void, Never>?
    private var didLoad = false
    private static let log = Logger(subsystem: "com.leogotocool.leodrop", category: "tips")

    private init() {}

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
    private static let loadTimeout: UInt64 = 6_000_000_000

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
            isUnavailable = products.isEmpty
            didLoad = !products.isEmpty
        } catch {
            isUnavailable = products.isEmpty
            didLoad = false
        }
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
        guard purchasingID == nil else { return }
        purchasingID = product.id
        defer { purchasingID = nil }

        guard let result = try? await product.purchase() else {
            Self.log.error("purchase failed for \(product.id, privacy: .public)")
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
        switch result {
        case .verified(let transaction):
            await transaction.finish()
        case .unverified(let transaction, let error):
            // 验签失败不能给用户发货，但必须 finish：不结束的话这条交易会被
            // `Transaction.updates` 反复投递，每次启动都重来一遍。
            Self.log.error("tip transaction unverified: \(String(describing: error), privacy: .public)")
            await transaction.finish()
        }
    }

    private static func sorted(_ products: [Product]) -> [Product] {
        productIDs.compactMap { id in products.first { $0.id == id } }
    }
}
