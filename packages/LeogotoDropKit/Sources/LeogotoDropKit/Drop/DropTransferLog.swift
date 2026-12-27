import Foundation
import Network
import os

/// Local diagnostics only. Events must never contain names, payloads, IPs or pairing data.
public enum DropTransferLog {
    private static let log = Logger(subsystem: "com.leogotodrop.app", category: "transfer")
    private static let queue = DispatchQueue(label: "LeoDrop.transferLog", qos: .utility)
    private static let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LeoDrop-transfer.log")
    private static let previous = url.appendingPathExtension("old")

    public static func snapshot() -> String {
        queue.sync {
            [previous, url].compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
        }
    }

    static func write(_ event: String) {
        log.notice("\(event, privacy: .public)")
        queue.async {
            let fm = FileManager.default
            let line = ISO8601DateFormatter().string(from: Date()) + " " + event + "\n"
            do {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 >= 256 * 1024 {
                    try? fm.removeItem(at: previous)
                    try fm.moveItem(at: url, to: previous)
                }
                if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                try file.seekToEnd()
                try file.write(contentsOf: Data(line.utf8))
            } catch { log.error("Unable to append transfer log") }
        }
    }

    static func route(_ endpoint: NWEndpoint?) -> String {
        switch endpoint {
        case let .service(_, _, _, interface): return "bonjour/\(interface?.name ?? "auto")"
        case let .hostPort(host, port):
            let family: String
            switch host {
            case .ipv4: family = "v4"
            case .ipv6: family = "v6"
            default: family = "host"
            }
            return "\(family)/\(host.interface?.name ?? "auto"):\(port.rawValue)"
        default: return "unknown"
        }
    }

    static func code(_ error: Error) -> String {
        if let network = error as? NWError { return String(describing: network) }
        let ns = error as NSError
        return "\(ns.domain)/\(ns.code)"
    }
}
