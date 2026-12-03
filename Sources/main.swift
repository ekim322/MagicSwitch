import Cocoa
import ServiceManagement

final class MagicSwitchApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let keyboard = Keyboard()
    private let link = PeerLink()
    private let handoff = Handoff()
    private let controls = Controls()
    private let setup = SetupWindow()
    private let menu = NSMenu()
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let defaults = UserDefaults.standard
    private var wasConnected = false
    private var lastNotice = ""
    private var refreshTimer: Timer?
    private var progressHUD: DispatchWorkItem?
    private var linkNotice = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        controls.pressed = { [unowned self] in switchFromKeyboard() }
        controls.start()
        menu.delegate = self
        status.menu = menu
        status.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "MagicSwitch")
        status.button?.toolTip = "MagicSwitch"

        handoff.isPeerAvailable = { [unowned self] in link.connected }
        handoff.address = { [unowned self] in keyboard.selected.map { Keyboard.normalized($0.addressString) } }
        handoff.isLocal = { [unowned self] in keyboard.selected?.isConnected() == true }
        handoff.connect = { [unowned self] done in keyboard.changeConnection(to: true, done: done) }
        handoff.release = { [unowned self] done in keyboard.changeConnection(to: false, done: done) }
        handoff.send = { [unowned self] data in link.send(data) }
        handoff.report = { [unowned self] message in notify(message) }
        handoff.onAcquired = { [unowned self] in recordTrial("receivedKeyboard") }
        handoff.onSent = { [unowned self] in recordTrial("sentKeyboard") }
        link.onData = { [unowned self] data in handoff.receive(data) }
        link.onChange = { [unowned self] in
            let lostConnection = wasConnected && !link.connected
            wasConnected = link.connected
            if lostConnection { handoff.peerDisconnected() }
            if link.connected { linkNotice = "" }
            refreshSetup()
        }
        link.onNotice = { [unowned self] message in linkNotice = message; notify(message) }
        link.start()
        if !defaults.bool(forKey: "finishedSetup") { openSetup() }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshSetup()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSetup()
        return true
    }

    private func recordTrial(_ key: String) {
        defaults.set(true, forKey: key)
        if defaults.bool(forKey: "sentKeyboard") && defaults.bool(forKey: "receivedKeyboard") {
            defaults.set(true, forKey: "finishedSetup")
        }
        refreshSetup()
    }

    private func resetTrial() {
        for key in ["sentKeyboard", "receivedKeyboard", "finishedSetup"] { defaults.removeObject(forKey: key) }
    }

    private func notify(_ message: String) {
        lastNotice = message
        progressHUD?.cancel()
        if handoff.busy {
            let display = DispatchWorkItem { [weak self] in self?.controls.show(message) }
            progressHUD = display
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: display)
        } else {
            controls.show(message)
        }
        status.button?.toolTip = message
        refreshSetup()
    }

    @objc private func openSetup() {
        setup.open()
        refreshSetup()
    }

    private func refreshSetup() {
        guard setup.isVisible else { return }
        guard let device = keyboard.selected else {
            let hasDevices = !keyboard.paired.isEmpty
            var actions: [SetupAction] = []
            if hasDevices { actions.append(SetupAction("Choose keyboard…", chooseKeyboard)) }
            actions.append(SetupAction("Open Bluetooth Settings", openBluetooth))
            setup.render("Which keyboard do you want to switch?",
                         "Pair your Magic Keyboard in Bluetooth settings on both Macs. When it appears here, choose it to continue.",
                         actions: actions)
            return
        }
        if let name = link.pairingName {
            setup.render("Pair with \(name)", "Follow the pairing prompt on both Macs.", actions: [])
        } else if link.trustedName == nil {
            let peers = link.candidates
            if peers.isEmpty {
                setup.render("Open MagicSwitch on your other Mac",
                             linkNotice.isEmpty ? "\(device.nameOrAddress ?? "Your keyboard") is selected. Keep both Macs awake on the same local network and allow Local Network access if asked." : linkNotice,
                             actions: [SetupAction("Choose a different keyboard…", chooseKeyboard)])
            } else {
                let actions = peers.count > 4 ? [SetupAction("Choose your Mac…", choosePeer)] : peers.map { peer in
                    SetupAction("Pair with " + peer.name) { [unowned self] in link.pair(with: peer.id) }
                }
                setup.render("Which Mac will share your keyboard?",
                             "Choose your other Mac. You’ll confirm a code once so the two Macs can recognize each other next time.",
                             actions: actions)
            }
        } else if !link.connected {
            setup.render("Waiting for " + (link.trustedName ?? "your other Mac"),
                         "Open MagicSwitch on both Macs. They reconnect automatically. You can also try connecting this keyboard directly.",
                         actions: [SetupAction("Use keyboard here", claimHere)])
        } else if defaults.bool(forKey: "finishedSetup") {
            var actions = [SetupAction("Done", setup.close)]
            if SMAppService.mainApp.status == .notRegistered {
                actions.append(SetupAction("Open MagicSwitch at Login", toggleLogin))
            }
            setup.render("You’ve switched both ways", device.isConnected() ? "Type a few words below with your Magic Keyboard. Use \(controls.shortcutLabel) whenever you want to switch again." : "Use the shortcut on the Mac holding the keyboard to bring it back here.", testTyping: device.isConnected(),
                         actions: actions)
        } else {
            let here = device.isConnected()
            let title = here ? "Try switching to " + (link.trustedName ?? "your other Mac") : "Try switching the keyboard here"
            let detail = here ? "On your Magic Keyboard, press \(controls.shortcutLabel). Type a few words on the other Mac, then use its switch shortcut to bring the keyboard back." : "On the Mac using your Magic Keyboard, press its switch shortcut. Or use the button here. Then type a few words to check where they go."
            let text = controls.shortcutActive ? detail : "This Mac’s shortcut is already in use. Choose a different one in the MagicSwitch menu under Switch shortcut, or use the button below."
            let actions = handoff.busy ? [] : [SetupAction(here ? "Switch to other Mac" : "Use keyboard here", here ? sendKeyboard : claimHere)]
            setup.render(title, text, testTyping: here, actions: actions)
        }
    }

    private func switchFromKeyboard() {
        guard let device = keyboard.selected else { openSetup(); return }
        if device.isConnected() { sendKeyboard() } else { claimHere() }
    }

    @objc private func sendKeyboard() {
        guard !handoff.busy else { return }
        guard link.connected else {
            if link.trustedName == nil { openSetup() }
            else { notify("Open MagicSwitch on \(link.trustedName ?? "your other Mac") to switch. Your keyboard stays here.") }
            return
        }
        handoff.switchAway()
    }

    @objc private func claimHere() {
        guard keyboard.selected != nil else { openSetup(); return }
        if !handoff.busy { handoff.claimHere() }
    }

    private func item(_ title: String, _ action: Selector? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let selected = keyboard.selected
        let here = selected?.isConnected() == true
        menu.addItem(item(here ? "Keyboard is on this Mac" : (selected?.name ?? "MagicSwitch")))
        if here {
            menu.addItem(item("Switch to " + (link.trustedName ?? "other Mac"), handoff.busy ? nil : #selector(sendKeyboard)))
        } else {
            menu.addItem(item("Use keyboard here", handoff.busy ? nil : #selector(claimHere)))
        }
        if !lastNotice.isEmpty { menu.addItem(item(lastNotice)) }
        menu.addItem(.separator())
        menu.addItem(item("Keyboard setup…", #selector(openSetup)))
        let shortcut = item("Switch shortcut" + (controls.shortcutActive ? " · " + controls.shortcutLabel : " · Choose a shortcut"))
        shortcut.submenu = controls.shortcutMenu()
        menu.addItem(shortcut)
        let settings = item("Settings")
        let options = NSMenu()
        options.addItem(item("Choose keyboard…", handoff.busy ? nil : #selector(chooseKeyboard)))
        if let name = link.trustedName {
            options.addItem(item("Forget " + name + "…", handoff.busy ? nil : #selector(forgetMac)))
        }
        let login = item("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        options.addItem(login)
        settings.submenu = options
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(item("Quit MagicSwitch", handoff.busy ? nil : #selector(quit)))
    }

    private func choosePeer() {
        let nearby = link.candidates
        guard !nearby.isEmpty else { refreshSetup(); return }
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 275, height: 26))
        for peer in nearby { picker.menu?.addItem(withTitle: peer.name, action: nil, keyEquivalent: "") }
        let alert = NSAlert()
        alert.messageText = "Which Mac will share your keyboard?"
        alert.accessoryView = picker
        alert.addButton(withTitle: "Pair…")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn, nearby.indices.contains(picker.indexOfSelectedItem) {
            link.pair(with: nearby[picker.indexOfSelectedItem].id)
        }
    }

    @objc private func chooseKeyboard() {
        guard !handoff.busy else { return }
        let devices = keyboard.paired
        guard !devices.isEmpty else { openBluetooth(); return }
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 275, height: 26))
        for device in devices { picker.menu?.addItem(withTitle: device.nameOrAddress, action: nil, keyEquivalent: "") }
        if let saved = keyboard.selected, let index = devices.firstIndex(of: saved) { picker.selectItem(at: index) }
        let alert = NSAlert()
        alert.messageText = "Choose your keyboard"
        alert.informativeText = "Select the same paired keyboard on both Macs."
        alert.accessoryView = picker
        alert.addButton(withTitle: "Use keyboard")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn, !handoff.busy, devices.indices.contains(picker.indexOfSelectedItem) else { return }
        let newDevice = devices[picker.indexOfSelectedItem]
        if keyboard.selected?.addressString != newDevice.addressString { resetTrial() }
        keyboard.choose(newDevice.addressString)
        openSetup()
    }

    @objc private func forgetMac() {
        guard !handoff.busy, let name = link.trustedName else { return }
        let alert = NSAlert()
        alert.messageText = "Forget \(name)?"
        alert.informativeText = "To switch with this Mac again, forget this pairing on both Macs and pair them again."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Forget Mac")
        if alert.runModal() == .alertSecondButtonReturn && !handoff.busy {
            resetTrial()
            link.forget()
            openSetup()
        }
    }

    @objc private func toggleLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled: try SMAppService.mainApp.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try SMAppService.mainApp.register()
            }
        } catch { notify(error.localizedDescription) }
    }

    @objc private func openBluetooth() {
        if let settings = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(settings)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let controller = MagicSwitchApp()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
