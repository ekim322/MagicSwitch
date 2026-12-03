import Foundation

/// Run with swiftc Sources/Handoff.swift Tests/HandoffTests.swift -o /tmp/test-handoff && /tmp/test-handoff
private final class Mac {
    var local = false
    var reachable = true
    var canConnect = true
    var canRelease = true
    var keyboard = "AA-BB-CC-DD-EE-FF"
    var outgoing = [Data]()
    var timers = [() -> Void]()
    var reports = [String]()
    var acquired = 0
    var sent = 0
    var releases = 0
    var connects = 0
    lazy var handoff: Handoff = {
        let h = Handoff { self.timers.append($0) }
        h.isPeerAvailable = { self.reachable }
        h.address = { self.keyboard }
        h.isLocal = { self.local }
        h.connect = { finish in
            self.connects += 1
            self.local = self.canConnect
            finish(self.local)
        }
        h.release = { finish in
            self.releases += 1
            self.local = !self.canRelease
            finish(self.canRelease)
        }
        h.send = { data in
            guard self.reachable else { return false }
            self.outgoing.append(data)
            return true
        }
        h.report = { self.reports.append($0) }
        h.onAcquired = { self.acquired += 1 }
        h.onSent = { self.sent += 1 }
        return h
    }()

    func deliver(to other: Mac, duplicate: Bool = false) {
        let packets = outgoing
        outgoing.removeAll()
        for packet in packets {
            other.handoff.receive(packet)
            if duplicate { other.handoff.receive(packet) }
        }
    }
    func drain(with other: Mac, duplicate: Bool = false) {
        for _ in 0..<12 where !outgoing.isEmpty || !other.outgoing.isEmpty {
            deliver(to: other, duplicate: duplicate)
            other.deliver(to: self, duplicate: duplicate)
        }
        precondition(outgoing.isEmpty && other.outgoing.isEmpty)
    }
}

@main
enum Tests {
    static func main() {
        roundTrip()
        claimAndRecover()
        directConnection()
        timeoutBeforeRelease()
        lostAcknowledgement()
        changedSelection()
        overlappingRequests()
        disconnectDuringRelease()
        print("8 handoff scenarios passed")
    }

    private static func roundTrip() {
        let a = Mac(), b = Mac()
        a.local = true
        for from in [a, b] {
            let to = from === a ? b : a
            from.handoff.switchAway()
            from.handoff.switchAway()
            precondition(from.local && from.releases == 0)
            from.drain(with: to, duplicate: true)
            precondition(!from.local && to.local && from.sent == 1 && to.acquired == 1)
            precondition(!from.handoff.busy && !to.handoff.busy)
        }
    }

    private static func claimAndRecover() {
        let a = Mac(), b = Mac()
        a.local = true
        b.canConnect = false
        b.handoff.claimHere()
        b.drain(with: a)
        precondition(a.local && !b.local && a.connects == 1 && a.sent == 0)
        precondition(a.reports.last == "Switch failed. Keyboard reconnected here.")
        b.canConnect = true
        b.handoff.claimHere()
        b.drain(with: a)
        precondition(b.local && !a.local && b.acquired == 1 && a.sent == 1)
    }

    private static func directConnection() {
        let a = Mac()
        a.reachable = false
        a.handoff.claimHere()
        precondition(a.local && a.acquired == 0 && !a.handoff.busy)
        a.handoff.switchAway()
        precondition(a.local && a.releases == 0)
    }

    private static func timeoutBeforeRelease() {
        let a = Mac(), b = Mac()
        a.local = true
        a.handoff.switchAway()
        a.timers.forEach { $0() }
        a.deliver(to: b)
        b.deliver(to: a)
        b.timers.forEach { $0() }
        precondition(a.local && !a.handoff.busy && !b.handoff.busy && a.releases == 0)
    }

    private static func lostAcknowledgement() {
        let a = Mac(), b = Mac()
        a.local = true
        a.handoff.switchAway()
        a.deliver(to: b)
        b.deliver(to: a)
        a.deliver(to: b)
        a.timers.forEach { $0() }
        precondition(b.local && !a.local && a.connects == 0 && a.sent == 0 && !a.handoff.busy)
        b.deliver(to: a)
        precondition(a.sent == 0)
    }

    private static func changedSelection() {
        let a = Mac(), b = Mac()
        a.local = true
        b.keyboard = "FF-EE-DD-CC-BB-AA"
        a.handoff.switchAway()
        a.drain(with: b)
        precondition(a.releases == 0 && !a.handoff.busy && !b.handoff.busy)
    }

    private static func overlappingRequests() {
        let a = Mac(), b = Mac()
        a.local = true
        a.handoff.switchAway()
        b.handoff.claimHere()
        a.drain(with: b)
        precondition(a.local && a.releases == 0 && !a.handoff.busy && !b.handoff.busy)
    }

    private static func disconnectDuringRelease() {
        let a = Mac(), b = Mac()
        a.local = true
        var finishRelease: ((Bool) -> Void)?
        a.handoff.release = { finishRelease = $0 }
        a.handoff.switchAway()
        a.deliver(to: b)
        b.deliver(to: a)
        a.reachable = false
        a.handoff.peerDisconnected()
        a.local = false
        finishRelease?(true)
        precondition(a.local && !a.handoff.busy && a.reports.last == "Switch failed. Keyboard reconnected here.")
    }
}
