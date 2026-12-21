import LeoCore

public enum CoolTipConfiguration: TipConfiguration {
    public static let productIDs = (1...5).map { "com.leogotocool.tip.\($0)" }
    public static let cachePrefix = "cool"
}

public typealias CoolTipStore = TipStore<CoolTipConfiguration>
public typealias CoolTipTier = TipTier

@MainActor private let coolTips = CoolTipStore()

extension TipStore where Configuration == CoolTipConfiguration {
    public static var shared: CoolTipStore { coolTips }
}
