import Foundation

// Standalone check for MailRestoreLedger and MailLatency (the app target cannot be imported by the test target).
// Run from the repository root:
//   { echo "import Foundation"; sed -n "/Mail ledger begin/,/Mail ledger end/p" Sources/AshTermApp/Sessions/SessionStore+Rooms.swift; } > /tmp/ledger.swift
//   swiftc -parse-as-library /tmp/ledger.swift Tests/Standalone/MailLedgerTests.swift -o /tmp/ledger-check && /tmp/ledger-check

typealias Item = MailLatency.Item

@main struct Check {
    static var failures = 0
    static func expect(_ ok: Bool, _ name: String) {
        print(ok ? "ok   " : "FAIL ", name)
        if !ok { failures += 1 }
    }

    static func main() {
        var ledger = MailRestoreLedger()
        expect(ledger.shouldRestore(agentID: "a", read: 10, length: 50), "unread mail past the mark is restored")
        expect(!ledger.shouldRestore(agentID: "a", read: 10, length: 80), "but only once per run")
        expect(!ledger.shouldRestore(agentID: "b", read: 50, length: 50), "old read letters are not restored")
        expect(!ledger.shouldRestore(agentID: "b", read: 50, length: 90), "an agent already seen stays quiet even with new mail")
        expect(ledger.shouldRestore(agentID: "c", read: nil, length: 20), "mail never read is restored")
        expect(!ledger.shouldRestore(agentID: "d", read: nil, length: nil), "no mailbox, nothing to do")
        expect(!ledger.shouldRestore(agentID: "e", read: nil, length: 0), "an empty mailbox, nothing to do")
        expect(ledger.shouldRestore(agentID: "f", read: 500, length: 40), "a rewritten, shorter mailbox counts as unread")
        expect(ledger.shouldRestore(agentID: "g", read: -3, length: 40), "a damaged mark counts as unread")

        let t = Date(timeIntervalSince1970: 1000)
        let items = [Item(key: "m1:a", mailboxEnd: 10, sent: t), Item(key: "m2:a", mailboxEnd: 30, sent: t),
                     Item(key: "m3:a", mailboxEnd: 60, sent: t)]
        expect(MailLatency.newlyRead(items, previousMark: 10, mark: 60, logged: []) == ["m2:a", "m3:a"], "only letters after the old mark")
        expect(MailLatency.newlyRead(items, previousMark: 0, mark: 30, logged: []) == ["m1:a", "m2:a"], "and not past the new one")
        expect(MailLatency.newlyRead(items, previousMark: 0, mark: 60, logged: ["m1:a"]) == ["m2:a", "m3:a"], "a logged letter keeps its first time")
        expect(MailLatency.newlyRead(items, previousMark: 60, mark: 60, logged: []).isEmpty, "a second inbox reads nothing new")
        expect(MailLatency.newlyRead(items, previousMark: -5, mark: 10, logged: []) == ["m1:a"], "a damaged old mark reads from the start")

        expect(MailLatency.describe(0.4) == "0 s", "under a second")
        expect(MailLatency.describe(4) == "4 s", "seconds")
        expect(MailLatency.describe(125) == "2 min 5 s", "minutes and seconds")
        expect(MailLatency.describe(120) == "2 min", "whole minutes")
        expect(MailLatency.describe(3840) == "1 h 4 min", "hours and minutes")
        expect(MailLatency.describe(7200) == "2 h", "whole hours")
        expect(MailLatency.describe(-9) == "0 s", "never negative")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
