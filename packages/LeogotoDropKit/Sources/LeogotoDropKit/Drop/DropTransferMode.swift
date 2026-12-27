import Darwin
import Foundation
import Network

public enum DropTransferMode: String, CaseIterable, Sendable {
    case smart, lan, p2p
    public static let key = "leodrop.transferMode"
    public static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .smart
    }

    public var title: String {
        switch self {
        case .smart: return "智能传输路径选择（推荐）"
        case .lan: return "局域网传输"
        case .p2p: return "P2P 传输"
        }
    }

    public var hint: String {
        switch self {
        case .smart: return "同时尝试可用路径，优先使用先连通的路径。"
        case .lan: return "两设备需处于同一局域网。"
        case .p2p: return "两设备都需要开启蓝牙和 Wi-Fi（类似 AirDrop）。"
        }
    }

    // Network.framework 没有单独的 AWDL 接口类型。严格模式无法识别接口时拒绝连接。
    static func direct(_ name: String) -> Bool {
        name.hasPrefix("awdl") && Int(name.dropFirst(4)) != nil
    }

    func permits(_ path: NWPath?) -> Bool {
        guard self != .smart else { return true }
        guard let interfaces = path?.availableInterfaces, !interfaces.isEmpty else { return false }
        guard interfaces.allSatisfy({ allows($0.name) && $0.type != .cellular }) else { return false }
        if self == .p2p { return true }
        guard case let .hostPort(host, _)? = path?.remoteEndpoint else { return false }
        return Self.onLocalSubnet(host, interfaces: Set(interfaces.map(\.name)))
    }

    // 普通 TCP 也能连接路由器以外的手动地址。用实际出口的掩码验证 IPv4/IPv6。
    static func onLocalSubnet(_ host: NWEndpoint.Host, interfaces: Set<String>) -> Bool {
        let remote: Data
        switch host {
        case .ipv4(let address): remote = address.rawValue
        case .ipv6(let address): remote = address.rawValue
        default: return false
        }
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return false }
        defer { freeifaddrs(head) }
        var cursor = head
        while let entry = cursor?.pointee {
            cursor = entry.ifa_next
            guard interfaces.contains(String(cString: entry.ifa_name)),
                  entry.ifa_flags & UInt32(IFF_POINTOPOINT) == 0,
                  let address = entry.ifa_addr, let mask = entry.ifa_netmask else { continue }
            let family = Int32(address.pointee.sa_family)
            let offset: Int
            if family == AF_INET && remote.count == 4 {
                offset = MemoryLayout<sockaddr_in>.offset(of: \.sin_addr)!
            } else if family == AF_INET6 && remote.count == 16 {
                offset = MemoryLayout<sockaddr_in6>.offset(of: \.sin6_addr)!
            } else { continue }
            // Darwin 可能省略掩码末尾的零字节（例如 /8 仅提供一个字节）。
            let length = min(remote.count, Int(mask.pointee.sa_len) - offset)
            guard length > 0 else { continue }
            let local = Data(bytes: UnsafeRawPointer(address) + offset, count: remote.count)
            var bits = Data(bytes: UnsafeRawPointer(mask) + offset, count: length)
            bits.append(Data(count: remote.count - length))
            if bits.contains(where: { $0 != 0 }) && remote.indices.allSatisfy({
                (remote[$0] & bits[$0]) == (local[$0] & bits[$0])
            }) { return true }
        }
        return false
    }

    func allows(_ name: String) -> Bool {
        switch self {
        case .smart: return true
        case .lan: return !Self.direct(name)
        case .p2p: return Self.direct(name)
        }
    }
}

enum DropNetwork {
    static func tcp(_ mode: DropTransferMode = .smart) -> NWParameters {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = mode != .lan
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    static func routes(_ result: NWBrowser.Result) -> [NWEndpoint] {
        guard case let .service(name, type, domain, scope) = result.endpoint else { return [] }
        let interfaces = scope.map { [$0] } ?? result.interfaces
        if interfaces.isEmpty { return [result.endpoint] }
        return interfaces.filter { $0.type != .cellular }.map {
            .service(name: name, type: type, domain: domain, interface: $0)
        }
    }

    static func connections(_ endpoints: [NWEndpoint], mode: DropTransferMode) -> [NWConnection] {
        var routes = Set(endpoints)
        // Bonjour may initially report only Wi-Fi, or no interface at all for
        // nearby peers. Let Network resolve the service on a direct link.
        // RouteRace still checks the actual ready path before sending data.
        if mode == .p2p {
            for case let .service(name, type, domain, _) in endpoints {
                routes.insert(.service(name: name, type: type, domain: domain, interface: nil))
            }
        }
        return routes.compactMap { endpoint in
            let parameters = tcp(mode)
            if case let .service(_, _, _, interface?) = endpoint {
                guard mode.allows(interface.name) else { return nil }
                parameters.requiredInterface = interface
            } else if case let .hostPort(host, _) = endpoint, let interface = host.interface {
                guard mode.allows(interface.name) else { return nil }
                parameters.requiredInterface = interface
            } else if mode == .p2p {
                guard case .service = endpoint else { return nil }
                parameters.prohibitedInterfaces = endpoints.compactMap {
                    guard case let .service(_, _, _, interface?) = $0,
                          !mode.allows(interface.name) else { return nil }
                    return interface
                }
            }
            return NWConnection(to: endpoint, using: parameters)
        }
    }
}
