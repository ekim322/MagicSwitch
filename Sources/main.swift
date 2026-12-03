import Cocoa
import IOBluetooth
import MultipeerConnectivity

let service = "magicswitch"
let app = NSApplication.shared

let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

func invitationPanel(_ title: String, _ detail: String) -> NSAlert {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    app.activate(ignoringOtherApps: true)
    return alert
}

final class Switcher: NSObject, NSMenuDelegate, MCNearbyServiceBrowserDelegate,
                      MCNearbyServiceAdvertiserDelegate, MCSessionDelegate {
    let menu = NSMenu()
    let me = MCPeerID(displayName: String((Host.current().localizedName ?? "Mac").prefix(30)))
    lazy var session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
    lazy var browser = MCNearbyServiceBrowser(peer: me, serviceType: service)
    lazy var advertiser = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: nil, serviceType: service)
    var nearby = Set<MCPeerID>()
    var partner: MCPeerID?
    var pending: String?
    var notice = ""
    var busy = false
    var address: String? { UserDefaults.standard.string(forKey: "keyboard") }

    func start() {
        session.delegate = self
        browser.delegate = self
        advertiser.delegate = self
        browser.startBrowsingForPeers()
        advertiser.startAdvertisingPeer()
        status.button?.title = "Keyboard"
        menu.delegate = self
        status.menu = menu
    }

    func devices() -> [IOBluetoothDevice] {
        IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
    }

    func add(_ title: String, _ action: Selector? = nil, value: Any? = nil) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let paired = devices()
        let selected = paired.first { $0.addressString == address }
        let connected = partner.map { session.connectedPeers.contains($0) } ?? false
        add("Use keyboard on this Mac", connected && selected != nil && pending == nil && !busy ? #selector(claim) : nil)
        if !notice.isEmpty { add(notice) }
        menu.addItem(.separator())
        add("Choose your keyboard")
        for device in paired {
            add(device.name ?? device.addressString, #selector(selectDevice(_:)), value: device.addressString)
            menu.items.last?.state = device.addressString == address ? .on : .off
        }
        if paired.isEmpty { add("Pair your keyboard in Bluetooth settings") }
        menu.addItem(.separator())
        if let peer = partner {
            add((connected ? "Connected to " : "Connecting to ") + peer.displayName)
            add("Disconnect Macs", #selector(disconnect))
        } else {
            add("Connect to another Mac")
            for peer in nearby.sorted(by: { $0.displayName < $1.displayName }) {
                add(peer.displayName, #selector(invite(_:)), value: peer)
            }
            if nearby.isEmpty { add("Looking for Macs running MagicSwitch…") }
        }
        menu.addItem(.separator())
        add("Quit", #selector(quit))
    }

    @objc func quit() { app.terminate(nil) }
    @objc func disconnect() { session.disconnect(); partner = nil; pending = nil; notice = "" }
    @objc func selectDevice(_ item: NSMenuItem) {
        guard !busy, pending == nil, let value = item.representedObject as? String else { return }
        UserDefaults.standard.set(value, forKey: "keyboard")
        notice = ""
    }
    @objc func invite(_ item: NSMenuItem) {
        guard partner == nil, let peer = item.representedObject as? MCPeerID else { return }
        partner = peer
        notice = "Approve the invitation on the other Mac"
        browser.invitePeer(peer, to: session, withContext: nil, timeout: 30)
        DispatchQueue.main.asyncAfter(deadline: .now() + 32) {
            if self.partner == peer && !self.session.connectedPeers.contains(peer) {
                self.disconnect()
                self.notice = "Invitation expired. Select the other Mac again."
            }
        }
    }
    @objc func claim() {
        guard pending == nil, !busy, let peer = partner, let address = address else { return }
        let id = UUID().uuidString
        pending = id
        notice = "Waiting for the other Mac…"
        send(["release", id, address], to: peer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            if self.pending == id { self.pending = nil; self.notice = "No reply. Check the other Mac and try again." }
        }
    }
    func send(_ fields: [String], to peer: MCPeerID) {
        do { try session.send(JSONEncoder().encode(fields), toPeers: [peer], with: .reliable) }
        catch { pending = nil; notice = error.localizedDescription }
    }
    func handle(_ data: Data, from peer: MCPeerID) {
        guard peer == partner, session.connectedPeers.contains(peer),
              let fields = try? JSONDecoder().decode([String].self, from: data),
              fields.count == 3 else { return }
        let id = fields[1]
        if fields[0] == "error", pending == id {
            pending = nil; notice = "Check the keyboard selection on both Macs and retry."; return
        }
        let releasing = fields[0] == "release"
        guard releasing || (fields[0] == "ready" && pending == id) else { return }
        guard !busy, fields[2] == address, let device = devices().first(where: { $0.addressString == address }),
              !releasing || pending == nil else {
            if releasing { send(["error", id, ""], to: peer) }
            else { pending = nil }
            return
        }
        busy = true
        if !releasing { pending = nil }
        notice = releasing ? "Releasing keyboard…" : "Connecting keyboard…"
        DispatchQueue.global(qos: .userInitiated).async {
            var success = true
            if releasing && device.isConnected() { success = device.closeConnection() == 0 }
            if !releasing && !device.isConnected() {
                success = device.openConnection(nil, withPageTimeout: 8192, authenticationRequired: true) == 0
            }
            DispatchQueue.main.async {
                self.busy = false
                guard self.partner == peer else { return }
                self.notice = success ? (releasing ? "Keyboard released" : "Keyboard connected here") : "Bluetooth connection failed. Check Bluetooth settings."
                if releasing { self.send([success ? "ready" : "error", id, fields[2]], to: peer) }
            }
        }
    }
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peer: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async { self.nearby.insert(peer) }
    }
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peer: MCPeerID) {
        DispatchQueue.main.async { self.nearby.remove(peer) }
    }
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peer: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async {
            guard self.partner == nil else { invitationHandler(false, nil); return }
            let alert = invitationPanel("Connect to " + peer.displayName + "?", "Approve only if you just selected this Mac in MagicSwitch on your other Mac. It will be able to request the selected keyboard.")
            alert.addButton(withTitle: "Decline")
            alert.addButton(withTitle: "Connect")
            let accept = alert.runModal() == .alertSecondButtonReturn && self.partner == nil
            if accept { self.partner = peer }
            invitationHandler(accept, accept ? self.session : nil)
        }
    }
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            guard self.partner == peerID else { return }
            if state == .notConnected { self.partner = nil; self.pending = nil }
            self.notice = ""
        }
    }
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        DispatchQueue.main.async { self.handle(data, from: peerID) }
    }
    func session(_ session: MCSession, didReceive stream: InputStream, withName: String, fromPeer: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName: String, fromPeer: MCPeerID, with: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName: String, fromPeer: MCPeerID, at: URL?, withError: Error?) {}
}
let switcher = Switcher()
app.setActivationPolicy(.accessory)
switcher.start()
app.run()
