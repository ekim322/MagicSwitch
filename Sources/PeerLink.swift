import AppKit
import CryptoKit
import MultipeerConnectivity

// Discovery names are display hints. Only a peer that possesses the approved
// private key can open a channel that delivers handoff requests.
private struct PeerHello: Codable {
    let key: Data
    let challenge: Data

    var commitment: Data { Data(SHA256.hash(data: key + challenge)) }
}

private struct PeerPacket: Codable {
    enum Kind: String, Codable { case approval, data }
    let kind: Kind
    let sequence: UInt64
    let body: Data
}

private struct SavedMac: Codable {
    let key: Data
    let name: String

    var id: String { key.base64EncodedString() }
}

private struct PeerChannel {
    let transmit: SymmetricKey
    let receive: SymmetricKey
    let code: String
    var sent: UInt64 = 0
    var received: UInt64 = 0

    init(identity: Curve25519.KeyAgreement.PrivateKey, local: PeerHello, remote: PeerHello) throws {
        let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote.key)
        let secret = try identity.sharedSecretFromKeyAgreement(with: publicKey)
        let localFirst = local.key.lexicographicallyPrecedes(remote.key)
        let endpoints = localFirst ? [local, remote] : [remote, local]
        let salt = endpoints.reduce(into: Data()) { $0 += $1.key + $1.challenge }
        func derive(_ label: String) -> SymmetricKey {
            secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                sharedInfo: Data(("MagicSwitch-v1/" + label).utf8), outputByteCount: 32)
        }
        transmit = derive(localFirst ? "low-to-high" : "high-to-low")
        receive = derive(localFirst ? "high-to-low" : "low-to-high")
        let number = derive("compare").withUnsafeBytes { bytes in
            bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        code = String(format: "%06u", number % 1_000_000)
    }

    mutating func seal(_ kind: PeerPacket.Kind, _ data: Data) throws -> Data {
        sent += 1
        let packet = PeerPacket(kind: kind, sequence: sent, body: data)
        let cleartext = try JSONEncoder().encode(packet)
        let box = try AES.GCM.seal(cleartext, using: transmit)
        return box.combined!
    }

    mutating func open(_ data: Data) throws -> PeerPacket {
        let box = try AES.GCM.SealedBox(combined: data)
        let cleartext = try AES.GCM.open(box, using: receive)
        let packet = try JSONDecoder().decode(PeerPacket.self, from: cleartext)
        guard packet.sequence == received + 1 else { throw CocoaError(.fileReadCorruptFile) }
        received = packet.sequence
        return packet
    }
}

final class PeerLink: NSObject, MCNearbyServiceBrowserDelegate, MCNearbyServiceAdvertiserDelegate, MCSessionDelegate, NSWindowDelegate {
    var onChange: () -> Void = {}
    var onData: (Data) -> Void = { _ in }
    var onNotice: (String) -> Void = { _ in }
    var trustedName: String? { saved?.name }
    var pairingName: String? { compareCodes && !connected ? peer?.displayName : nil }
    var candidates: [(id: String, name: String)] {
        found.map { (id: $0.key, name: $0.value.displayName) }.sorted { $0.name < $1.name }
    }
    private(set) var connected = false
    private var localPeer: MCPeerID!
    private var identity: Curve25519.KeyAgreement.PrivateKey!
    private var id: String { identity.publicKey.rawRepresentation.base64EncodedString() }
    private var saved: SavedMac?
    private let savedKey = "approvedMacV1"
    private let service = "magicswitch"
    private var browser: MCNearbyServiceBrowser?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var found: [String: MCPeerID] = [:]
    private var peer: MCPeerID?
    private var expectedID: String?
    private var session: MCSession?
    private var localHello: PeerHello?
    private var remoteCommitment: Data?
    private var compareCodes = false
    private var remoteHello: PeerHello?
    private var channel: PeerChannel?
    private var localApproved = false
    private var remoteApproved = false
    private var pairingPanel: NSPanel?
    private var retry: Timer?

    func start() {
        guard browser == nil else { return }
        do { identity = try Self.loadIdentity() }
        catch { onNotice("Couldn’t save this Mac’s pairing identity. Check access to Application Support."); return }
        var name = Host.current().localizedName ?? "Mac"
        while name.utf8.count > 63 { name.removeLast() }
        localPeer = MCPeerID(displayName: name.isEmpty ? "Mac" : name)
        if let data = UserDefaults.standard.data(forKey: savedKey) {
            saved = try? JSONDecoder().decode(SavedMac.self, from: data)
        }
        let serviceBrowser = MCNearbyServiceBrowser(peer: localPeer, serviceType: service)
        let serviceAdvertiser = MCNearbyServiceAdvertiser(peer: localPeer,
            discoveryInfo: ["id": id, "protocol": "3"], serviceType: service)
        browser = serviceBrowser
        advertiser = serviceAdvertiser
        serviceBrowser.delegate = self
        serviceAdvertiser.delegate = self
        serviceBrowser.startBrowsingForPeers()
        serviceAdvertiser.startAdvertisingPeer()
        retry = Timer.scheduledTimer(withTimeInterval: 6, repeats: true) { [weak self] _ in self?.reconnect() }
    }

    private static func loadIdentity() throws -> Curve25519.KeyAgreement.PrivateKey {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let folder = support.appendingPathComponent("MagicSwitch", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent("local-identity")
        if FileManager.default.fileExists(atPath: file.path) {
            return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(contentsOf: file))
        }
        let key = Curve25519.KeyAgreement.PrivateKey()
        try key.rawRepresentation.write(to: file, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return key
    }

    func forget() {
        saved = nil
        UserDefaults.standard.removeObject(forKey: savedKey)
        end()
    }

    func pair(with id: String) {
        guard let candidate = found[id], session == nil, saved == nil || saved?.id == id else { return }
        invite(candidate, id: id, manual: true)
    }

    private func reconnect() {
        guard session == nil, let saved = saved, let candidate = found[saved.id],
              id < saved.id else { return }
        invite(candidate, id: saved.id, manual: false)
    }

    private func invite(_ target: MCPeerID, id targetID: String, manual: Bool) {
        let link = begin(peer: target, expectedID: targetID, compareCodes: manual)
        let metadata = ["id": id, "mode": manual ? "pair" : "reconnect"]
        browser?.invitePeer(target, to: link, withContext: try? JSONEncoder().encode(metadata), timeout: 20)
    }

    private func begin(peer: MCPeerID, expectedID: String, compareCodes: Bool) -> MCSession {
        self.peer = peer
        self.expectedID = expectedID
        self.compareCodes = compareCodes
        let link = MCSession(peer: localPeer, securityIdentity: nil, encryptionPreference: .required)
        link.delegate = self
        session = link
        let challenge = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        localHello = PeerHello(key: identity.publicKey.rawRepresentation, challenge: challenge)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self, weak link] in
            guard let self, let link, self.session === link, !self.connected else { return }
            let timedOut = self.compareCodes
            self.end()
            if timedOut { self.onNotice("Pairing timed out. Choose the other Mac and confirm the code on both screens.") }
        }
        onChange()
        return link
    }

    private func end() {
        let old = session
        session = nil
        old?.disconnect()
        closePairingPanel()
        peer = nil
        expectedID = nil
        localHello = nil
        remoteCommitment = nil
        remoteHello = nil
        channel = nil
        connected = false
        localApproved = false
        remoteApproved = false
        onChange()
    }

    @discardableResult func send(_ data: Data) -> Bool {
        guard connected else { return false }
        return writePacket(.data, data)
    }

    private func writePacket(_ kind: PeerPacket.Kind, _ data: Data) -> Bool {
        guard let peer, let session, channel != nil else { return false }
        do {
            let bytes = try channel!.seal(kind, data)
            try session.send(bytes, toPeers: [peer], with: .reliable)
            return true
        } catch {
            // The handoff controller handles a failed send before it handles a
            // lost peer. Avoid reentering it while this call is on its stack.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.session === session else { return }
                self.end()
            }
            return false
        }
    }

    private func receive(_ data: Data, from peer: MCPeerID, session link: MCSession) {
        guard session === link, self.peer == peer, data.count <= 65536 else { return }
        do {
            if remoteCommitment == nil {
                // Commit both sides to their random challenges before revealing either.
                // Otherwise an active intermediary could search for a matching short code.
                guard data.count == 32, let localHello else { end(); return }
                remoteCommitment = data
                try link.send(JSONEncoder().encode(localHello), toPeers: [peer], with: .reliable)
                return
            }
            if channel == nil {
                let hello = try JSONDecoder().decode(PeerHello.self, from: data)
                guard let localHello, hello.key.count == 32, hello.challenge.count == 32,
                      hello.commitment == remoteCommitment, hello.key != localHello.key,
                      hello.key.base64EncodedString() == expectedID else { end(); return }
                remoteHello = hello
                channel = try PeerChannel(identity: identity, local: localHello, remote: hello)
                if !compareCodes && saved?.key == hello.key {
                    accept()
                } else {
                    showComparison(for: peer, code: channel!.code)
                }
                return
            }

            let packet = try channel!.open(data)
            switch packet.kind {
            case .approval:
                remoteApproved = true
                finishPairing()
            case .data:
                if connected { onData(packet.body) }
            }
        } catch { end() }
    }

    private func showComparison(for peer: MCPeerID, code: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 195),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "Pair with " + peer.displayName
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let label = NSTextField(labelWithString: code)
        label.font = .monospacedDigitSystemFont(ofSize: 34, weight: .medium)
        let instructions = NSTextField(wrappingLabelWithString:
            "Check the code on your other Mac. If the codes match, choose Pair on both screens.")
        instructions.alignment = .center
        instructions.widthAnchor.constraint(equalToConstant: 305).isActive = true
        let accept = NSButton(title: "Pair", target: self, action: #selector(confirmCode))
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPairing))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [cancel, accept])
        let stack = NSStackView(views: [label, instructions, buttons])
        stack.orientation = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let content = panel.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        panel.center()
        pairingPanel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func closePairingPanel() {
        let panel = pairingPanel
        pairingPanel = nil
        panel?.delegate = nil
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSPanel, window === pairingPanel else { return }
        pairingPanel = nil
        cancelPairing()
    }

    @objc private func confirmCode() {
        guard pairingPanel != nil, !localApproved else { return }
        closePairingPanel()
        accept()
    }

    @objc private func cancelPairing() {
        end()
        onNotice("Pairing canceled.")
    }

    private func accept() {
        localApproved = true
        if writePacket(.approval, Data()) { finishPairing() }
    }

    private func finishPairing() {
        guard localApproved, remoteApproved, !connected, let peer, let remoteHello else { return }
        let approved = SavedMac(key: remoteHello.key, name: peer.displayName)
        saved = approved
        UserDefaults.standard.set(try? JSONEncoder().encode(approved), forKey: savedKey)
        connected = true
        onChange()
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peer: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async {
            guard info?["protocol"] == "3", let key = info?["id"], key != self.id,
                  Data(base64Encoded: key)?.count == 32 else { return }
            self.found[key] = peer
            self.reconnect()
            self.onChange()
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peer: MCPeerID) {
        DispatchQueue.main.async {
            self.found = self.found.filter { $0.value != peer }
            self.onChange()
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async { self.onNotice("Can’t find nearby Macs. Check Local Network access for MagicSwitch.") }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async { self.onNotice("Can’t advertise this Mac. Check Local Network access for MagicSwitch.") }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peer: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async {
            guard let context, context.count < 512,
                  let metadata = try? JSONDecoder().decode([String: String].self, from: context),
                  let key = metadata["id"], key != self.id, Data(base64Encoded: key)?.count == 32,
                  self.saved?.id == key || (self.saved == nil && metadata["mode"] == "pair") else {
                invitationHandler(false, nil); return
            }
            if self.session != nil {
                // Resolve crossing invitations by keeping the lower key's invitation.
                guard !self.connected, self.peer == peer, self.id > key, self.channel == nil else {
                    invitationHandler(false, nil); return
                }
                self.end()
            }
            invitationHandler(true, self.begin(peer: peer, expectedID: key, compareCodes: metadata["mode"] == "pair"))
        }
    }

    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            guard self.session === session, self.peer == peerID else { return }
            if state == .notConnected {
                let wasPairing = self.compareCodes && !self.connected
                self.end()
                if wasPairing { self.onNotice("Pairing ended. Open MagicSwitch on both Macs and try again.") }
                return
            }
            if state == .connected, let hello = self.localHello {
                do { try session.send(hello.commitment, toPeers: [peerID], with: .reliable) }
                catch { self.end() }
            }
        }
    }
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        DispatchQueue.main.async { self.receive(data, from: peerID, session: session) }
    }
    func session(_ session: MCSession, didReceive stream: InputStream, withName: String, fromPeer: MCPeerID) { stream.close() }
    func session(_ session: MCSession, didStartReceivingResourceWithName: String, fromPeer: MCPeerID, with: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName: String, fromPeer: MCPeerID, at: URL?, withError: Error?) {}
}
