import Foundation

/// Owns one switch at a time. Call all entry points and Bluetooth completions on the main queue.
final class Handoff {
    var isPeerAvailable: () -> Bool = { false }
    var address: () -> String? = { nil }
    var isLocal: () -> Bool = { false }
    var connect: (@escaping (Bool) -> Void) -> Void = { $0(false) }
    var release: (@escaping (Bool) -> Void) -> Void = { $0(false) }
    var send: (Data) -> Bool = { _ in false }
    var report: (String) -> Void = { _ in }
    var onAcquired: () -> Void = {}
    var onSent: () -> Void = {}

    private enum Message: String, Codable {
        case claim, offer, ready, released, connected, failed, free, wrongKeyboard, occupied
    }

    private struct Transaction: Codable, Equatable {
        let id: UUID
        let keyboard: String
    }

    private struct Packet: Codable {
        let action: Message
        let transaction: Transaction
    }

    private enum Stage {
        case waitingForOffer, waitingForReady, waitingForRelease, waitingForResult
        case releasing, connecting, restoring, connectingDirectly
    }

    private var stage: Stage?
    private var active: Transaction?
    private var linkLost = false
    private var completed = [UUID]()
    private let scheduleTimeout: (@escaping () -> Void) -> Void
    var busy: Bool { active != nil }

    init(scheduleTimeout: @escaping (@escaping () -> Void) -> Void = { action in
        DispatchQueue.main.asyncAfter(deadline: .now() + 18, execute: action)
    }) {
        self.scheduleTimeout = scheduleTimeout
    }

    private var keyboard: String? {
        address()?.replacingOccurrences(of: "-", with: ":").uppercased()
    }

    private func startTransaction() -> Transaction? {
        guard !busy else { return nil }
        guard let keyboard else {
            report("Choose your paired keyboard first.")
            return nil
        }
        return Transaction(id: UUID(), keyboard: keyboard)
    }

    func switchAway() {
        guard let transaction = startTransaction() else { return }
        guard isLocal() else {
            report("Use the shortcut on the Mac holding the keyboard, or choose Use keyboard here.")
            return
        }
        guard isPeerAvailable() else {
            report("The other Mac is unavailable. The keyboard is still here.")
            return
        }
        offer(transaction)
    }

    func claimHere() {
        guard let transaction = startTransaction() else { return }
        guard !isLocal() else {
            report("Keyboard connected here.")
            return
        }
        guard isPeerAvailable() else {
            connectHere(transaction, directly: true)
            return
        }
        enter(.waitingForOffer, transaction, "Asking for the keyboard…")
        if !transmit(.claim, transaction) { connectHere(transaction, directly: true) }
    }

    func receive(_ data: Data) {
        guard data.count <= 2048, let packet = try? JSONDecoder().decode(Packet.self, from: data) else { return }
        let transaction = packet.transaction
        guard !completed.contains(transaction.id) else { return }

        if packet.action == .claim || packet.action == .offer {
            guard transaction.keyboard == keyboard else {
                _ = transmit(.wrongKeyboard, transaction)
                return
            }
            if active == transaction {
                // A retransmitted initial request must never release a keyboard twice.
                guard stage == .waitingForOffer && packet.action == .offer else { return }
            } else if busy {
                _ = transmit(.occupied, transaction)
                return
            }
            if packet.action == .claim {
                if isLocal() { offer(transaction) }
                else { _ = transmit(.free, transaction) }
            } else {
                enter(.waitingForRelease, transaction, "Waiting for the keyboard…")
                if !transmit(.ready, transaction) { finish("Lost contact with the other Mac.") }
            }
            return
        }

        guard active == transaction else { return }
        switch (stage, packet.action) {
        case (.waitingForOffer, .free):
            connectHere(transaction, directly: true)
        case (.waitingForReady, .ready):
            releaseHere(transaction)
        case (.waitingForRelease, .released):
            connectHere(transaction, directly: false)
        case (.waitingForResult, .connected):
            finish("Keyboard connected to the other Mac.")
            onSent()
        case (.waitingForResult, .failed):
            restore(transaction)
        case (.waitingForOffer, .occupied), (.waitingForReady, .occupied):
            finish("Another switch is in progress. Try again in a moment.")
        case (.waitingForOffer, .wrongKeyboard), (.waitingForReady, .wrongKeyboard):
            finish("Choose the same paired keyboard on both Macs.")
        case (.waitingForRelease, .failed):
            finish("The other Mac couldn’t release the keyboard. Try again.")
        default:
            break
        }
    }

    func peerDisconnected() {
        guard let active else { return }
        linkLost = true
        switch stage {
        case .waitingForOffer:
            connectHere(active, directly: true)
        case .waitingForResult:
            unconfirmed()
        case .waitingForReady, .waitingForRelease:
            finish("Lost contact with the other Mac. Open MagicSwitch there and retry.")
        default:
            // Bluetooth is still working. Its completion owns recovery and the final message.
            break
        }
    }

    private func offer(_ transaction: Transaction) {
        enter(.waitingForReady, transaction, "Checking the other Mac…")
        if !transmit(.offer, transaction) { finish("Couldn’t reach the other Mac. Try again.") }
    }

    private func releaseHere(_ transaction: Transaction) {
        guard isLocal(), keyboard == transaction.keyboard else {
            _ = transmit(.failed, transaction)
            finish("Keyboard connection changed. Try again.")
            return
        }
        enter(.releasing, transaction, "Releasing the keyboard…")
        release { success in
            guard self.active == transaction, self.stage == .releasing else { return }
            guard success, !self.isLocal() else {
                _ = self.transmit(.failed, transaction)
                if self.isLocal() { self.finish("Couldn’t release the keyboard. It’s still here.") }
                else { self.restore(transaction) }
                return
            }
            if self.linkLost { self.restore(transaction); return }
            self.enter(.waitingForResult, transaction, "Waiting for the other Mac to connect…")
            if !self.transmit(.released, transaction) { self.restore(transaction) }
        }
    }

    private func connectHere(_ transaction: Transaction, directly: Bool) {
        let connectingStage: Stage = directly ? .connectingDirectly : .connecting
        enter(connectingStage, transaction, "Connecting the keyboard here…")
        connect { _ in
            guard self.active == transaction, self.stage == connectingStage else { return }
            let connected = self.isLocal()
            let coordinated = !directly && !self.linkLost
            var acknowledged = false
            if coordinated { acknowledged = self.transmit(connected ? .connected : .failed, transaction) }
            if connected {
                self.finish("Keyboard connected here.")
                if coordinated && acknowledged { self.onAcquired() }
            } else if coordinated && acknowledged {
                self.finish("Connection failed. The other Mac will try to reconnect.")
            } else {
                self.finish("Couldn’t connect here. Check the keyboard in Bluetooth settings.")
            }
        }
    }

    private func restore(_ transaction: Transaction) {
        enter(.restoring, transaction, "Restoring the keyboard here…")
        connect { _ in
            guard self.active == transaction, self.stage == .restoring else { return }
            self.finish(self.isLocal() ? "Switch failed. Keyboard reconnected here." :
                        "Switch failed. Reconnect your keyboard in Bluetooth settings.")
        }
    }

    private func unconfirmed() {
        // A lost acknowledgement can mean the destination is already typing. Reclaiming could interrupt it.
        finish(isLocal() ? "Keyboard connected here." :
                "The other Mac didn’t confirm. Try typing there, or choose Use keyboard here.")
    }

    private func enter(_ next: Stage, _ transaction: Transaction, _ message: String) {
        if active == nil { linkLost = false }
        active = transaction
        stage = next
        report(message)
        switch next {
        case .waitingForReady, .waitingForRelease, .waitingForOffer, .waitingForResult:
            scheduleTimeout { [weak self] in
                guard let self, self.active == transaction, self.stage == next else { return }
                switch next {
                case .waitingForResult: self.unconfirmed()
                case .waitingForOffer: self.connectHere(transaction, directly: true)
                default: self.finish("The other Mac didn’t respond. Try again.")
                }
            }
        default: break
        }
    }

    private func transmit(_ action: Message, _ transaction: Transaction) -> Bool {
        guard let packet = try? JSONEncoder().encode(Packet(action: action, transaction: transaction)) else { return false }
        return send(packet)
    }

    private func finish(_ message: String) {
        if let active {
            completed.append(active.id)
            if completed.count > 64 { completed.removeFirst() }
        }
        active = nil
        stage = nil
        linkLost = false
        report(message)
    }
}
