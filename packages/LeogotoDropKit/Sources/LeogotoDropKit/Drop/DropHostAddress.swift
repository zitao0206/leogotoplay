import Darwin
import Foundation

/// 本机在局域网里的地址。
///
/// 只用来显示给人看（手输、二维码、排查），不参与连接决策——连接永远走
/// Bonjour 端点或用户给的地址。优先 Wi-Fi 口，其次任意非回环 IPv4。
public enum DropHostAddress {
    public static func primaryIPv4() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var candidates: [(name: String, address: String)] = []
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr else { continue }
            guard addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let text = String(cString: host)
            guard !text.hasPrefix("127."), !text.hasPrefix("169.254.") else { continue }
            candidates.append((String(cString: current.pointee.ifa_name), text))
        }

        if let wifi = candidates.first(where: { $0.name == "en0" }) { return wifi.address }
        return candidates.first?.address
    }

    /// 把 `NWEndpoint` 里的地址整理成能存、能显示的形态。
    ///
    /// - 去掉 IPv6 的 `%en0` 这类 scope 后缀：接口名只在对方机器上成立，存下来跨设备连接会走错网卡。
    /// - 链路本地 IPv6（`fe80::`）没有 scope 就不可用，直接当成没有地址，让界面回退到
    ///   「附近设备」，而不是把一串 `fe80::18cc:…%en0` 丢给用户看。
    public static func normalizedHost(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let bare = trimmed.split(separator: "%", maxSplits: 1).first.map(String.init) ?? trimmed
        let address = bare.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return nil }
        if address.lowercased().hasPrefix("fe80:") { return nil }
        return address
    }

    /// 对端地址：`192.168.1.5:58419`；端口未知就只给地址，地址为空返回 nil。
    public static func endpoint(host: String?, port: UInt16?) -> String? {
        guard let host = normalizedHost(host) else { return nil }
        guard let port else { return host }
        return "\(host):\(port)"
    }

    /// `192.168.1.5:58419`，端口未知时只给地址。
    public static func hostPort(_ port: UInt16?) -> String? {
        guard let address = primaryIPv4() else { return nil }
        guard let port else { return address }
        return "\(address):\(port)"
    }
}
