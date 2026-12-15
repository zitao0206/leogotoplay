import Foundation
import StoreKit

/// 通用 StoreKit 2 自动续期订阅引擎。
///
/// `LeoCore` 不绑定具体 App：商品 ID、兜底价格、管理页地址和人文案都来自
/// `SubscriptionConfiguration`，由各 App 注入。
/// - 「是否付费」永远以 `Transaction.currentEntitlements` 为准，不落本地标记。
/// - 上次校验结果只作为首屏占位，避免订阅用户先看到未订阅状态再闪成已订阅。
/// - 启动时加载商品 + 刷新权益，回到前台再刷新一次；`Transaction.updates` 常驻监听。
@MainActor
public final class SubscriptionStore: ObservableObject {
    /// 上一次已校验通过的权益快照。只用于首屏占位，最终仍以 currentEntitlements 为准。
    private static let cachedActiveKey = "subscription.cached.isActive"
    private static let cachedExpirationKey = "subscription.cached.expiration"

    public let configuration: SubscriptionConfiguration
    private let defaults = UserDefaults.standard

    public init(configuration: SubscriptionConfiguration) {
        self.configuration = configuration
        let cachedActive = defaults.bool(forKey: Self.cachedActiveKey)
        let cachedExpiration = defaults.object(forKey: Self.cachedExpirationKey) as? Date
        let cacheStillValid = cachedExpiration.map { $0 > Date() } ?? true
        isActive = cachedActive && cacheStillValid
        expirationDate = isActive ? cachedExpiration : nil
    }

    @Published public private(set) var product: Product?
    @Published public private(set) var isActive = false
    @Published public private(set) var expirationDate: Date?
    @Published public private(set) var isBusy = false
    /// 至少完成过一次权益校验。首屏可据此显示「正在确认订阅状态」，
    /// 避免在 StoreKit 返回前先按未订阅渲染，造成订阅用户看到状态闪一下。
    @Published public private(set) var hasLoadedEntitlements = false
    /// 商品正在从 App Store 拉取（首屏可显示加载态）
    @Published public private(set) var isLoadingProduct = false
    /// 最近一次拉商品失败的原因：区分「StoreKit 报错」与「App Store 没返回这个商品」
    @Published public private(set) var productLoadFailure: String?
    /// 一次性提示（购买失败、待处理、恢复结果等），由界面弹 toast
    @Published public var message: String?

    private var started = false
    private var updates: Task<Void, Never>?

    /// DEBUG 下的本地模拟启动参数命中后，直接给结果，方便截图与验收。
    #if DEBUG
    private var mockMode = false
    #endif

    // MARK: - 调试：关闭所有订阅

    #if DEBUG
    /// 「关闭所有订阅」开关的存储键（macOS Me 页 Debug 卡片）
    public static let debugUnlockAllKey = "debug.subscription.unlockAll"

    /// 打开后忽略真实权益，所有订阅动作直接放行 —— 方便在没有沙盒账号的机器上
    /// 验收付费墙后面的功能。只存在于 Debug 构建，Release 里这段代码根本不会编进去。
    @Published public private(set) var debugUnlockAll =
        UserDefaults.standard.bool(forKey: debugUnlockAllKey)

    public func setDebugUnlockAll(_ value: Bool) {
        guard debugUnlockAll != value else { return }
        UserDefaults.standard.set(value, forKey: Self.debugUnlockAllKey)
        debugUnlockAll = value
    }
    #endif

    /// 判断「这一下能不能走」的唯一入口：正常就是真实订阅状态，
    /// Debug 下还可能被上面的开关强制打开。
    public var isUnlocked: Bool {
        #if DEBUG
        if debugUnlockAll { return true }
        #endif
        return isActive
    }

    public var renewalText: String? {
        guard let expirationDate else { return nil }
        return DateText.ymd(expirationDate)
    }

    /// 商品价格：能读到商品就用 App Store 的本地化价格，读不到时退回配置中的兜底价格。
    public var priceText: String {
        product?.displayPrice ?? configuration.fallbackPrice
    }

    // MARK: - 生命周期

    public func start() async {
        guard !started else { return }
        started = true

        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains(configuration.mockActiveArgument) || args.contains(configuration.mockNoneArgument) {
            mockMode = true
            isActive = args.contains(configuration.mockActiveArgument)
            expirationDate = isActive
                ? Calendar.current.date(byAdding: .year, value: 1, to: Date())
                : nil
            hasLoadedEntitlements = true
            return
        }
        #endif

        await refresh()
        observeTransactions()
    }

    /// 回到前台时补一次刷新（首启可能因网络拿不到商品；权益可能刚在别的设备续费）
    public func refreshOnActive() async {
        #if DEBUG
        if mockMode { return }
        #endif
        guard started else {
            await start()
            return
        }
        if product == nil { await loadProduct() }
        await refreshEntitlements()
    }

    /// 一次完整刷新：商品 + 权益
    public func refresh() async {
        await loadProduct()
        await refreshEntitlements()
    }

    /// 拉商品。`force` 为 true 时即使已有商品也重新拉（购买失败后重试用）。
    ///
    /// 关键点：`Product.products(for:)` 查不到商品时不抛错，只返回空数组。
    /// 这里把「抛错」和「空数组」分开记在 `productLoadFailure` 里。
    public func loadProduct(force: Bool = false) async {
        guard !isLoadingProduct else { return }
        if !force, product != nil { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        productLoadFailure = nil
        do {
            let products = try await Product.products(for: [configuration.productID])
            product = products.first
            if product == nil {
                productLoadFailure = TextTemplate.fill(
                    configuration.messages.productMissing,
                    [configuration.productID]
                )
            }
        } catch {
            product = nil
            productLoadFailure = error.localizedDescription
        }
        #if DEBUG
        print("[Subscription] bundle=\(Bundle.main.bundleIdentifier ?? "-") id=\(configuration.productID) "
              + "count=\(product == nil ? 0 : 1) failure=\(productLoadFailure ?? "nil")")
        #endif
    }

    /// 以当前有效权益刷新状态（含自动续期的下一次到期日）
    public func refreshEntitlements() async {
        var latest: Date?
        var active = false
        for await result in Transaction.currentEntitlements {
            // 未通过签名校验的交易一律忽略，避免伪造凭证
            guard case .verified(let transaction) = result else { continue }
            guard transaction.productID == configuration.productID else { continue }
            guard transaction.revocationDate == nil else { continue }
            if let expiry = transaction.expirationDate, expiry < Date() { continue }
            active = true
            latest = transaction.expirationDate
        }
        isActive = active
        expirationDate = latest
        hasLoadedEntitlements = true

        // 只缓存展示用快照，不回写为权益依据；下次启动先用它挡住首屏空窗。
        defaults.set(active, forKey: Self.cachedActiveKey)
        if let latest {
            defaults.set(latest, forKey: Self.cachedExpirationKey)
        } else {
            defaults.removeObject(forKey: Self.cachedExpirationKey)
        }
    }

    private func observeTransactions() {
        updates?.cancel()
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else { continue }
                await transaction.finish()
                await self?.refreshEntitlements()
            }
        }
    }

    // MARK: - 操作

    public func purchase() async {
        guard !isBusy else { return }

        #if DEBUG
        if mockMode {
            isBusy = true
            try? await Task.sleep(nanoseconds: 700_000_000)
            isActive = true
            expirationDate = Calendar.current.date(byAdding: .year, value: 1, to: Date())
            isBusy = false
            message = configuration.messages.purchaseSuccess
            return
        }
        #endif

        // 商品还没拿到时先重拉一次；仍为空就再过一遍 App Store 同步（用户已明确点了订阅，
        // 这里出现登录框是可接受的），很多「首启没连上商店」的设备就是这么恢复的。
        if product == nil { await loadProduct(force: true) }
        if product == nil {
            try? await AppStore.sync()
            await loadProduct(force: true)
        }
        guard let product else {
            message = unavailableMessage(detail: productLoadFailure)
            return
        }

        isBusy = true
        defer { isBusy = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    message = configuration.messages.verificationFailed
                    return
                }
                await transaction.finish()
                await refreshEntitlements()
                message = isActive ? configuration.messages.purchaseSuccess : nil
            case .userCancelled:
                break
            case .pending:
                message = configuration.messages.pending
            @unknown default:
                break
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// 商品拿不到时的提示：Debug 下把真实原因带上，避免所有失败都变成「请稍后再试」。
    private func unavailableMessage(detail: String?) -> String {
        #if DEBUG
        if let detail, !detail.isEmpty {
            return configuration.messages.storeUnavailablePrefix + detail
        }
        #endif
        return configuration.messages.storeUnavailable
    }

    public func restore() async {
        guard !isBusy else { return }

        #if DEBUG
        if mockMode {
            message = isActive
                ? configuration.messages.restoreSuccess
                : configuration.messages.restoreEmpty
            return
        }
        #endif

        isBusy = true
        defer { isBusy = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            message = isActive
                ? configuration.messages.restoreSuccess
                : configuration.messages.restoreEmpty
        } catch {
            message = configuration.messages.restoreFailedPrefix + error.localizedDescription
        }
    }

    /// 管理订阅兜底地址（Apple 订阅管理页）
    public func manageURL() -> URL? {
        configuration.manageURL
    }
}
