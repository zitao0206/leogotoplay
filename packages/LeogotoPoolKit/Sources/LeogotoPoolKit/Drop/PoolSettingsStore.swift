import Combine
import Foundation

/// 池子设置的持久化。放 UserDefaults，只在主线程读写。
@MainActor
public final class PoolSettingsStore: ObservableObject {
    public static let shared = PoolSettingsStore()

    private static let key = "leopool.settings.v1"

    @Published public var value: PoolSettings {
        didSet { persist() }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let decoded = try? JSONDecoder.pool.decode(PoolSettings.self, from: data) {
            self.value = decoded
        } else {
            self.value = .default
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder.pool.encode(value) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
