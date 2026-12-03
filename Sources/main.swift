import Cocoa
import Foundation

let app = NSApplication.shared
let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
let defaults = UserDefaults.standard
let menu = NSMenu()
func alert(_ message: String) {
    let panel = NSAlert()
    panel.messageText = message
    app.activate(ignoringOtherApps: true)
    panel.runModal()
}
func matches(_ value: String, _ pattern: String) -> Bool {
    value.range(of: pattern, options: .regularExpression) != nil
}
class Actions: NSObject {
    @objc func configure() {
        let panel = NSAlert()
        panel.messageText = "Configure keyboard handoff"
        panel.informativeText = "Enter the other Mac’s SSH destination and the keyboard’s Bluetooth address on separate lines."
        let field = NSTextView(frame: NSRect(x: 0,y: 0,width: 360,height: 48))
        field.isRichText = false
        field.string = (defaults.string(forKey:"peer") ?? "user@other-mac.local") + "\n" + (defaults.string(forKey:"address") ?? "AA-BB-CC-DD-EE-FF")
        panel.accessoryView = field
        panel.addButton(withTitle:"Save")
        panel.addButton(withTitle:"Cancel")
        app.activate(ignoringOtherApps: true)
        guard panel.runModal() == .alertFirstButtonReturn else { return }
        let lines = field.string.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }
        guard lines.count == 2, matches(lines[0],"^[A-Za-z0-9_][A-Za-z0-9_.-]*@[A-Za-z0-9][A-Za-z0-9.-]*$"), matches(lines[1],"^(?:[A-Fa-f0-9]{2}[:-]){5}[A-Fa-f0-9]{2}$") else { alert("Check the SSH destination and Bluetooth address."); return }
        defaults.set(lines[0], forKey:"peer")
        defaults.set(lines[1], forKey:"address")
    }
    @objc func claim() {
        guard let peer = defaults.string(forKey:"peer"), let address = defaults.string(forKey:"address") else { configure(); return }
        let paths = ["/opt/homebrew/bin/blueutil","/usr/local/bin/blueutil"]
        guard let local = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else { alert("Install blueutil with Homebrew on both Macs first."); return }
        item.button?.title = "Switching…"
        item.menu = nil
        DispatchQueue.global().async {
            func run(_ command: String,_ args: [String]) throws {
                let p = Process()
                p.executableURL = URL(fileURLWithPath:command)
                p.arguments = args
                let pipe = Pipe()
                p.standardError = pipe
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus != 0 { throw NSError(domain:"MagicSwitch",code:Int(p.terminationStatus),userInfo:[NSLocalizedDescriptionKey:String(decoding:data,as:UTF8.self).isEmpty ? "Command failed: " + command : String(decoding:data,as:UTF8.self)]) }
            }
            var failure: String?
            do {
                try run("/usr/bin/ssh",["-oBatchMode=yes","-oConnectTimeout=5","-oStrictHostKeyChecking=yes",peer,"PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin; export PATH; if test \"$(blueutil --is-connected " + address + ")\" = 1; then blueutil --disconnect " + address + "; else command -v blueutil >/dev/null; fi"])
                try run(local,["--connect",address])
                try run(local,["--wait-connect",address,"10"])
            } catch { failure = error.localizedDescription }
            let message = failure
            DispatchQueue.main.async {
                item.button?.title = "Keyboard"
                item.menu = menu
                if let message = message { alert(message) }
            }
        }
    }
}
let actions = Actions()
item.button?.title = "Keyboard"
for (title, action) in [("Use keyboard on this Mac",#selector(Actions.claim)),("Configure…",#selector(Actions.configure))] {
    menu.addItem(withTitle:title,action:action,keyEquivalent:"").target = actions
}
menu.addItem(withTitle:"Quit",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
item.menu = menu
app.setActivationPolicy(.accessory)
app.run()
