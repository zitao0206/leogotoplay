import Darwin
import Foundation

/// 本机在局域网里的地址。
///
/// 只用来显示给人看（手输、二维码、排查），不参与连接决策——连接永远走
/// Bonjour 端点或用户给的地址。优先 Wi-Fi 口，其次任意非回环 IPv4。
public enum PoolHostAddress {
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

    /// `192.168.1.5:58419`，端口未知时只给地址。
    public static func hostPort(_ port: UInt16?) -> String? {
        guard let address = primaryIPv4() else { return nil }
        guard let port else { return address }
        return "\(address):\(port)"
    }
}
