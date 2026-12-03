import AppKit

struct SetupAction {
    let title: String
    let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.title = title
        self.run = run
    }
}

final class SetupWindow: NSObject {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 245),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let stack = NSStackView()
    private var lastLayout: [String] = []
    private var actions: [SetupAction] = []
    private let typingField = NSTextField()
    var isVisible: Bool { window.isVisible }

    override init() {
        super.init()
        window.title = "MagicSwitch"
        typingField.placeholderString = "Type here to test your Magic Keyboard"
        typingField.setAccessibilityLabel("Test your Magic Keyboard")
        window.isReleasedWhenClosed = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let content = window.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -26),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        window.center()
    }

    func open() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() { window.close() }

    func render(_ title: String, _ detail: String, testTyping: Bool = false, actions: [SetupAction]) {
        self.actions = actions
        let layout = [title, detail, String(testTyping)] + actions.map(\.title)
        guard layout != lastLayout else { return }
        lastLayout = layout
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = .systemFont(ofSize: 22, weight: .semibold)
        let body = NSTextField(wrappingLabelWithString: detail)
        body.textColor = .secondaryLabelColor
        body.font = .systemFont(ofSize: 14)
        for label in [heading, body] {
            stack.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        if testTyping {
            stack.addArrangedSubview(typingField)
            typingField.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            if window.isKeyWindow { window.makeFirstResponder(typingField) }
        } else {
            typingField.stringValue = ""
        }
        for (index, action) in actions.enumerated() {
            let button = NSButton(title: action.title, target: self, action: #selector(run(_:)))
            button.bezelStyle = .rounded
            button.tag = index
            stack.addArrangedSubview(button)
        }
        let height = max(215, stack.fittingSize.height + 58)
        window.setContentSize(NSSize(width: 430, height: height))
    }

    @objc private func run(_ button: NSButton) {
        guard actions.indices.contains(button.tag) else { return }
        actions[button.tag].run()
    }
}
