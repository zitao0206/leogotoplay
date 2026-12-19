import Foundation
import MultipeerConnectivity
import Network

/// 只交换发现信息。配对和传输仍通过原有监听器，不接受 MCSession 邀请。
@MainActor
final class DropNearbyDiscovery: NSObject, MCNearbyServiceBrowserDelegate, MCNearbyServiceAdvertiserDelegate {
    private static let service = "leodrop-near"
    private var browser: MCNearbyServiceBrowser?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var localID = ""
    private var found: [MCPeerID: DropPeerInfo] = [:]
    private var changed: (([String: DropPeerInfo]) -> Void)?

    func start(id: String, name: String, kind: String, changed: @escaping ([String: DropPeerInfo]) -> Void) {
        stop()
        localID = id
        self.changed = changed
        let identity = MCPeerID(displayName: String(UUID().uuidString.prefix(12)))
        let info = ["id": id, "name": String(name.prefix(32)), "kind": kind]
        let ad = MCNearbyServiceAdvertiser(peer: identity, discoveryInfo: info, serviceType: Self.service)
        let search = MCNearbyServiceBrowser(peer: identity, serviceType: Self.service)
        advertiser = ad
        browser = search
        ad.delegate = self
        search.delegate = self
        ad.startAdvertisingPeer()
        search.startBrowsingForPeers()
    }

    func stop() {
        browser?.stopBrowsingForPeers()
        advertiser?.stopAdvertisingPeer()
        browser = nil
        advertiser = nil
        found.removeAll()
        changed = nil
    }

    nonisolated static func peer(_ info: [String: String]?, excluding local: String) -> DropPeerInfo? {
        guard let info, let id = info["id"], UUID(uuidString: id) != nil, id != local,
              let name = info["name"], !name.isEmpty,
              let kind = info["kind"], ["mac", "phone", "pad"].contains(kind) else { return nil }
        return DropPeerInfo(id: id, name: String(name.prefix(32)), kind: kind, rootPath: "/LeoDrop")
    }

    nonisolated static func route(_ id: String) -> NWEndpoint {
        .service(name: DropBonjourName.make(deviceID: id), type: "_leodrop._tcp", domain: "local.", interface: nil)
    }

    private func publish() {
        changed?(Dictionary(found.values.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest }))
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor [weak self] in
            guard let self, self.browser === browser, let peer = Self.peer(info, excluding: localID) else { return }
            found[peerID] = peer
            publish()
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor [weak self] in
            guard let self, self.browser === browser else { return }
            found.removeValue(forKey: peerID)
            publish()
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(false, nil)
    }
}
