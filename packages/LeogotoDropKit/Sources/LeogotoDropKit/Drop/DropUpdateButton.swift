import SwiftUI

struct DropStoreLookup: Decodable {
    struct Listing: Decodable {
        let bundleId: String?
        let kind: String?
        let version: String?
        let trackViewUrl: URL?
    }
    let results: [Listing]

    enum Result: Equatable {
        case current, unavailable, newer(String, URL)
    }

    func result(bundle: String, kind: String, installed: String) -> Result {
        guard let app = results.first(where: { $0.bundleId == bundle && $0.kind == kind }),
              let version = app.version else { return .unavailable }
        func parts(_ value: String) -> [Int]? {
            let fields = value.components(separatedBy: ".")
            let numbers = fields.compactMap(Int.init)
            return numbers.count == fields.count && numbers.allSatisfy { $0 >= 0 } ? numbers : nil
        }
        guard let remote = parts(version), let local = parts(installed) else { return .unavailable }
        for index in 0..<max(remote.count, local.count) {
            let a = index < remote.count ? remote[index] : 0
            let b = index < local.count ? local[index] : 0
            if a < b { return .current }
            if a > b {
                guard let url = app.trackViewUrl, url.scheme == "https", url.host == "apps.apple.com" else { return .unavailable }
                return .newer(version, url)
            }
        }
        return .current
    }

    static func check() async throws -> Result {
        guard let id = Bundle.main.bundleIdentifier,
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              var components = URLComponents(string: "https://itunes.apple.com/lookup") else { return .unavailable }
        #if os(macOS)
        let entity = "macSoftware", kind = "mac-software"
        #else
        let entity = "software", kind = "software"
        #endif
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: id),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")
        ]
        guard let url = components.url else { return .unavailable }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Self.self, from: data).result(bundle: id, kind: kind, installed: version)
    }
}

public struct DropUpdateButton: View {
    @Environment(\.openURL) private var openURL
    @State private var checking = false
    @State private var message = ""
    @State private var link: URL?
    @State private var showing = false
    private let localize: (String) -> String
    /// 当前界面语言码。中文界面本来就以中文文案为 key，不能当成「缺译」处理。
    private let languageCode: (() -> String)?

    /// 兜底英文：万一某个语言包还没带上这几条词，也不要露出中文原文。
    private static let englishFallback: [String: String] = [
        "检查更新": "Check for Updates",
        "正在检查…": "Checking…",
        "当前已是最新版本": "You're up to date.",
        "在当前地区的 App Store 中未找到此应用的版本信息。": "Version information is unavailable in your region's App Store.",
        "发现新版本": "Update available",
        "检查更新失败，请稍后再试。": "Couldn't check for updates. Please try again later.",
        "关闭": "Close"
    ]

    private func text(_ key: String) -> String {
        let value = localize(key)
        guard value == key else { return value }
        // 取词原样返回 key：中文界面属正常（key 就是中文），其他语言才是缺译，兜底英文。
        guard let code = languageCode?(), !code.hasPrefix("zh") else { return value }
        return Self.englishFallback[key] ?? value
    }

    public init(
        localize: @escaping (String) -> String,
        languageCode: (() -> String)? = nil
    ) {
        self.localize = localize
        self.languageCode = languageCode
    }

    public var body: some View {
        Button(text(checking ? "正在检查…" : "检查更新")) {
            guard !checking else { return }
            checking = true
            Task { @MainActor in
                defer { checking = false }
                link = nil
                do {
                    switch try await DropStoreLookup.check() {
                    case .current: message = text("当前已是最新版本")
                    case .unavailable: message = text("在当前地区的 App Store 中未找到此应用的版本信息。")
                    case let .newer(version, url):
                        message = text("发现新版本") + " " + version
                        link = url
                    }
                } catch {
                    message = text("检查更新失败，请稍后再试。")
                }
                showing = true
            }
        }
        .disabled(checking)
        .alert(message, isPresented: $showing) {
            if let link { Button("App Store") { openURL(link) } }
            Button(text("关闭"), role: .cancel) {}
        }
    }
}
