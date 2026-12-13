import Foundation
import StoreKit

/// LeoCool Pro 年订阅（StoreKit 2，自动续期订阅）。
///
/// 上架要点：
/// - 只有一条自动续期订阅商品（$6.99/年），商品 ID 见 `productID`，必须在 App Store Connect 建同 ID 商品。
/// - 「是否付费」永远以 `Transaction.currentEntitlements` 为准，不落本地标记：卸载重装、换机、恢复购买、
///   退款撤销都能自动对上。
/// - 启动时加载商品 + 刷新权益，回到前台再刷新一次；`Transaction.updates` 常驻监听续费 / 退款 / 跨设备购买。
@MainActor
public final class SubscriptionStore: ObservableObject {
    public static let shared = SubscriptionStore()

    /// App Store Connect 里建的同款自动续期订阅商品 ID
    public static let productID = "com.leogotoplay.leocool.pro.yearly"

    /// 上一次已校验通过的权益快照。只用于首屏占位，最终仍以 currentEntitlements 为准。
    private static let cachedActiveKey = "subscription.cached.isActive"
    private static let cachedExpirationKey = "subscription.cached.expiration"

    private let defaults = UserDefaults.standard

    private init() {
        // 订阅用户打开 Me 时，StoreKit 的权益枚举可能还没结束。先用上次校验结果占位，
        // 随后 refreshEntitlements 会用真实权益覆盖；这样首屏就不会从「未订阅」闪成「已订阅」。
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
    /// （后者几乎都是 ASC 侧问题：商品 ID 不在当前 App 记录下 / 状态未就绪 / 包与 ASC 记录 Bundle ID 对不上）
    @Published public private(set) var productLoadFailure: String?
    /// 一次性提示（购买失败、待处理、恢复结果等），由界面弹 toast
    @Published public var message: String?

    private var started = false
    private var updates: Task<Void, Never>?

    /// DEBUG 下的本地模拟：-subMockActive / -subMockNone 直接给结果，方便截图与验收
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

    /// 商品价格：能读到商品就用 App Store 的本地化价格，读不到时退回与 ASC 一致的 $6.99
    public var priceText: String {
        product?.displayPrice ?? "$6.99"
    }

    // MARK: - 生命周期

    public func start() async {
        guard !started else { return }
        started = true

        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-subMockActive") || args.contains("-subMockNone") {
            mockMode = true
            isActive = args.contains("-subMockActive")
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
    /// 关键点：`Product.products(for:)` 查不到商品时**不抛错**，只返回空数组。
    /// 旧实现把「抛错」和「空数组」一起吞成 `product = nil`，界面上只能看到一句
    /// 「暂时无法连接 App Store」，没法判断到底是网络问题还是 ASC 侧商品不可见。
    /// 现在把两者分开记在 `productLoadFailure` 里。
    public func loadProduct(force: Bool = false) async {
        guard !isLoadingProduct else { return }
        if !force, product != nil { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        productLoadFailure = nil
        do {
            let products = try await Product.products(for: [Self.productID])
            product = products.first
            if product == nil {
                productLoadFailure = "App Store 没有返回商品 \(Self.productID)"
            }
        } catch {
            product = nil
            productLoadFailure = error.localizedDescription
        }
        #if DEBUG
        print("[Subscription] bundle=\(Bundle.main.bundleIdentifier ?? "-") id=\(Self.productID) "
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
            guard transaction.productID == Self.productID else { continue }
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
            message = "订阅已开启，感谢支持！"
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
            message = Self.unavailableMessage(detail: productLoadFailure)
            return
        }

        isBusy = true
        defer { isBusy = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    message = "购买校验失败，请稍后在 App Store 账户里查看。"
                    return
                }
                await transaction.finish()
                await refreshEntitlements()
                message = isActive ? "订阅已开启，感谢支持！" : nil
            case .userCancelled:
                break
            case .pending:
                message = "购买待处理，完成后会自动激活。"
            @unknown default:
                break
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// 商品拿不到时的提示：把真实原因带上，避免所有失败都变成一句「请稍后再试」。
    /// 真机上出现「没有返回商品」基本只有三种原因：商品 ID 不在当前 App 记录下、
    /// 商品状态没到 Ready to Submit、真机包的 Bundle ID 与 ASC 记录不一致。
    static func unavailableMessage(detail: String?) -> String {
        #if DEBUG
        if let detail, !detail.isEmpty {
            return "暂时无法连接 App Store：\(detail)"
        }
        #endif
        return "暂时无法连接 App Store，请稍后再试。"
    }

    public func restore() async {
        guard !isBusy else { return }

        #if DEBUG
        if mockMode {
            message = isActive ? "已恢复购买" : "没有找到可恢复的订阅"
            return
        }
        #endif

        isBusy = true
        defer { isBusy = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            message = isActive ? "已恢复购买" : "没有找到可恢复的订阅"
        } catch {
            message = "恢复失败：\(error.localizedDescription)"
        }
    }

    /// 管理订阅兜底地址（Apple 订阅管理页）
    public func manageURL() -> URL? {
        URL(string: "https://apps.apple.com/account/subscriptions")
    }
}
