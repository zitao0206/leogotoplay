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

    @Published public private(set) var product: Product?
    @Published public private(set) var isActive = false
    @Published public private(set) var expirationDate: Date?
    @Published public private(set) var isBusy = false
    /// 商品正在从 App Store 拉取（首屏可显示加载态）
    @Published public private(set) var isLoadingProduct = false
    /// 一次性提示（购买失败、待处理、恢复结果等），由界面弹 toast
    @Published public var message: String?

    private var started = false
    private var updates: Task<Void, Never>?

    /// DEBUG 下的本地模拟：-subMockActive / -subMockNone 直接给结果，方便截图与验收
    #if DEBUG
    private var mockMode = false
    #endif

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

    public func loadProduct() async {
        guard product == nil, !isLoadingProduct else { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        do {
            let products = try await Product.products(for: [Self.productID])
            product = products.first
        } catch {
            product = nil
        }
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

        if product == nil { await loadProduct() }
        guard let product else {
            message = "暂时无法连接 App Store，请稍后再试。"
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
