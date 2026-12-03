import AppKit
import Carbon

private let hotKeySignature: OSType = 0x4D675377 // MgSw

private struct SwitchShortcut {
    let label: String
    let key: Int
    let modifiers: Int

    static let choices = [
        SwitchShortcut(label: "⌃⌘ Return", key: kVK_Return, modifiers: controlKey | cmdKey),
        SwitchShortcut(label: "⌃⇧ Space", key: kVK_Space, modifiers: controlKey | shiftKey),
        SwitchShortcut(label: "⌘⇧ F12", key: kVK_F12, modifiers: cmdKey | shiftKey)
    ]
}

private let switchEventHandler: EventHandlerUPP = { _, event, context in
    guard let event, let context else { return OSStatus(eventNotHandledErr) }
    var identifier = EventHotKeyID()
    let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &identifier)
    guard result == noErr, identifier.signature == hotKeySignature else {
        return OSStatus(eventNotHandledErr)
    }
    let controls = Unmanaged<Controls>.fromOpaque(context).takeUnretainedValue()
    controls.handleHotKey(identifier.id, kind: GetEventKind(event))
    return noErr
}

final class Controls: NSObject {
    var pressed: () -> Void = {}
    private let preference = "switchShortcut"
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var keyIsDown = false
    private var hud: NSPanel?
    private var dismissal: DispatchWorkItem?
    private var choice: Int {
        let saved = UserDefaults.standard.integer(forKey: preference)
        return SwitchShortcut.choices.indices.contains(saved) ? saved : 0
    }

    var shortcutLabel: String { SwitchShortcut.choices[choice].label }
    var shortcutActive: Bool { hotKey != nil }

    func start() {
        guard handler == nil else { return }
        var types = [UInt32(kEventHotKeyPressed), UInt32(kEventHotKeyReleased)].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0)
        }
        let result = InstallEventHandler(GetApplicationEventTarget(), switchEventHandler,
                                         types.count, &types,
                                         Unmanaged.passUnretained(self).toOpaque(), &handler)
        if result == noErr { hotKey = register(choice) }
    }

    private func register(_ index: Int) -> EventHotKeyRef? {
        let shortcut = SwitchShortcut.choices[index]
        let id = EventHotKeyID(signature: hotKeySignature, id: UInt32(index + 1))
        var ref: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(shortcut.key), UInt32(shortcut.modifiers), id,
                                         GetApplicationEventTarget(), 0, &ref)
        return result == noErr ? ref : nil
    }

    fileprivate func handleHotKey(_ id: UInt32, kind: UInt32) {
        guard id == UInt32(choice + 1), shortcutActive else { return }
        if kind == UInt32(kEventHotKeyPressed) {
            keyIsDown = true
        } else if kind == UInt32(kEventHotKeyReleased), keyIsDown {
            keyIsDown = false
            pressed()
        }
    }

    func shortcutMenu() -> NSMenu {
        let result = NSMenu(title: "Switch shortcut")
        for (index, shortcut) in SwitchShortcut.choices.enumerated() {
            let item = result.addItem(withTitle: shortcut.label, action: #selector(changeShortcut(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == choice && shortcutActive ? .on : .off
        }
        return result
    }

    @objc private func changeShortcut(_ item: NSMenuItem) {
        if item.tag == choice && shortcutActive { return }
        guard handler != nil, let newHotKey = register(item.tag) else {
            show("Shortcut unavailable. Choose another shortcut.")
            return
        }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = newHotKey
        keyIsDown = false
        UserDefaults.standard.set(item.tag, forKey: preference)
        show("Switch shortcut on this Mac: " + shortcutLabel)
    }

    func show(_ message: String) {
        dismissal?.cancel()
        hud?.orderOut(nil)
        let label = NSTextField(wrappingLabelWithString: message)
        label.alignment = .center
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.maximumNumberOfLines = 0
        label.setAccessibilityLabel(message)
        let width = min(360, max(160, label.intrinsicContentSize.width + 40))
        label.preferredMaxLayoutWidth = width - 40
        let height = max(48, label.fittingSize.height + 28)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let rect = NSRect(x: visible.midX - width / 2, y: visible.maxY - height - 32,
                          width: width, height: height)
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.hasShadow = true
        window.collectionBehavior = [.transient, .canJoinAllSpaces, .fullScreenAuxiliary]
        let material = NSVisualEffectView(frame: NSRect(origin: .zero, size: rect.size))
        material.material = .hudWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 14
        material.layer?.masksToBounds = true
        label.frame = NSRect(x: 20, y: (height - label.fittingSize.height) / 2,
                             width: width - 40, height: label.fittingSize.height)
        material.addSubview(label)
        window.contentView = material
        hud = window
        window.orderFrontRegardless()
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        let hide = DispatchWorkItem { [weak self, weak window] in
            guard let self, let window, self.hud === window else { return }
            window.orderOut(nil)
            self.hud = nil
        }
        dismissal = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: hide)
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
