import Foundation
import MultipeerConnectivity
import Network

/// 近距离发现与用户确认。文件和消息仍走原有传输通道。
@MainActor
final class DropNearbyDiscovery: NSObject, MCNearbyServiceBrowserDelegate, MCNearbyServiceAdvertiserDelegate {
    private static let service = "leodrop-near"
    private var browser: MCNearbyServiceBrowser?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var identity: MCPeerID?
    private var localName = ""
    private var capable = Set<MCPeerID>()
    weak var responder: DropPresenceResponder?
    private var session: MCSession?
    private var target: MCPeerID?
    private var completion: ((Bool) -> Void)?
    private var localID = ""
    private var found: [MCPeerID: DropPeerInfo] = [:]
    private var changed: (([String: DropPeerInfo]) -> Void)?

    func start(id: String, name: String, kind: String, changed: @escaping ([String: DropPeerInfo]) -> Void) {
        stop()
        localID = id
        self.changed = changed
        let identity = MCPeerID(displayName: String(UUID().uuidString.prefix(12)))
        self.identity = identity
        localName = name
        var info = ["id": id, "name": String(name.prefix(32)), "kind": kind]
        if responder != nil { info["approval"] = "1" }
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
        finish(false)
        capable.removeAll()
        identity = nil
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
            if info?["approval"] == "1" { capable.insert(peerID) }
            found[peerID] = peer
            publish()
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor [weak self] in
            guard let self, self.browser === browser else { return }
            capable.remove(peerID)
            found.removeValue(forKey: peerID)
            publish()
        }
    }

    private struct Invitation: Codable {
        let sender: String
        let name: String
        let receiver: String
    }

    private func begin(_ identity: MCPeerID, peer: MCPeerID, completion: @escaping (Bool) -> Void) -> MCSession {
        let channel = MCSession(peer: identity, securityIdentity: nil, encryptionPreference: .required)
        self.completion = completion
        target = peer
        session = channel
        channel.delegate = self
        Task { [weak self, weak channel] in
            try? await Task.sleep(nanoseconds: 55_000_000_000)
            if let channel, self?.session === channel { self?.finish(false) }
        }
        return channel
    }

    private func finish(_ connected: Bool) {
        let callback = completion
        completion = nil
        target = nil
        let old = session
        session = nil
        old?.delegate = nil
        callback?(connected)
        // Let the other endpoint observe the connected state before closing.
        if connected {
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                old?.disconnect()
            }
        } else { old?.disconnect() }
    }

    /// nil means that the peer only supports the original TCP handshake.
    func requestApproval(id: String) async throws -> DropPeerInfo? {
        guard let browser, let identity,
              let (peer, info) = found.first(where: { $0.value.id == id && capable.contains($0.key) }) else { return nil }
        guard session == nil else { throw DropActionError.transferFailed("对方没有确认连接") }
        let context = try JSONEncoder().encode(Invitation(sender: localID, name: localName, receiver: id))
        let connected = await withCheckedContinuation { continuation in
            let channel = begin(identity, peer: peer) { continuation.resume(returning: $0) }
            browser.invitePeer(peer, to: channel, withContext: context, timeout: 50)
        }
        guard connected else { throw DropActionError.transferFailed("对方没有确认连接") }
        return info
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor [weak self] in
            guard let self, self.advertiser === advertiser, let identity, let responder,
                  session == nil, let context, context.count <= 1024,
                  let invite = try? JSONDecoder().decode(Invitation.self, from: context),
                  invite.receiver == localID, invite.sender != localID, UUID(uuidString: invite.sender) != nil,
                  !invite.name.isEmpty else { invitationHandler(false, nil); return }
            let request = DropPairRequest(deviceID: invite.sender, deviceName: String(invite.name.prefix(32)), kind: "mac")
            guard await responder.waitForPairDecision(request), self.advertiser === advertiser, session == nil else {
                invitationHandler(false, nil)
                return
            }
            let channel = begin(identity, peer: peerID) { [weak responder] connected in
                if connected { responder?.onPairAccepted?(request) }
            }
            invitationHandler(true, channel)
        }
    }
}

extension DropNearbyDiscovery: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor [weak self] in
            guard let self, self.session === session, target == peerID, state != .connecting else { return }
            finish(state == .connected)
        }
    }
    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
