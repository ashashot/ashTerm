import Foundation
// Standalone check for ChatLoopDetector (the app target cannot be imported by the test target).
// Run from the repository root:
//   sed -n '/ChatLoopDetector begin/,/ChatLoopDetector end/p' Sources/AshTermApp/Views/ProjectChatView.swift \
//     | sed '/^extension ChatLoopDetector.Turn/,/^}/d' > /tmp/detector.swift
//   swiftc -parse-as-library /tmp/detector.swift Tests/Standalone/ChatLoopDetectorTests.swift -o /tmp/loop-check && /tmp/loop-check

typealias Turn = ChatLoopDetector.Turn

func turn(_ from: String, _ to: String, _ text: String, user: Bool = false) -> Turn {
    Turn(from: from, to: [to], text: text, fromUser: user)
}

/// `rounds` rounds of the same letter and answer.
func pingPong(_ rounds: Int, a: String = "a", b: String = "b") -> [Turn] {
    (0..<rounds).flatMap { _ in [turn(a, b, "Please review"), turn(b, a, "Done, anything else?")] }
}

@main struct Check {
    static var failures = 0
    static func expect(_ ok: Bool, _ name: String) {
        print(ok ? "ok   " : "FAIL ", name)
        if !ok { failures += 1 }
    }

    static func main() {
        expect(ChatLoopDetector.detect(pingPong(3)) == .init(first: "a", second: "b"), "three identical rounds are a loop")
        expect(ChatLoopDetector.detect(pingPong(5)) != nil, "a longer loop is still found")
        expect(ChatLoopDetector.detect(pingPong(2)) == nil, "two rounds are not enough")
        expect(ChatLoopDetector.detect([]) == nil, "empty chat")

        var spaced = pingPong(3)
        spaced[2] = turn("a", "b", "  please   REVIEW ")
        expect(ChatLoopDetector.detect(spaced) != nil, "case and spacing do not hide a loop")

        var changed = pingPong(3)
        changed[4] = turn("a", "b", "Please review the new file")
        expect(ChatLoopDetector.detect(changed) == nil, "a changed letter breaks the loop")

        let early = pingPong(3) + [turn("b", "c", "Different topic")]
        expect(ChatLoopDetector.detect(early) == nil, "a newer letter to someone else ends it")

        let userBreak = pingPong(3) + [turn("user", "a", "Stop", user: true)]
        expect(ChatLoopDetector.detect(userBreak) == nil, "the user stepping in ends it")

        var userSpam = [Turn]()
        for _ in 0..<6 { userSpam.append(turn("user", "a", "Status?", user: true)) }
        expect(ChatLoopDetector.detect(userSpam) == nil, "the user repeating a question is no alarm")

        var toUser = [Turn]()
        for _ in 0..<6 { toUser.append(turn("a", "user", "Working on it")) }
        expect(ChatLoopDetector.detect(toUser) == nil, "an agent repeating to the user is no alarm")

        let broadcast = (0..<6).map { _ in Turn(from: "a", to: ["b", "c"], text: "Same news", fromUser: false) }
        expect(ChatLoopDetector.detect(broadcast) == nil, "broadcasts are no alarm")

        let oneSided = (0..<6).map { _ in turn("a", "b", "Ping") }
        expect(ChatLoopDetector.detect(oneSided) == nil, "one agent writing alone is not a conversation")

        let blank = (0..<3).flatMap { _ in [turn("a", "b", " "), turn("b", "a", "\n")] }
        expect(ChatLoopDetector.detect(blank) == nil, "empty letters are ignored")

        let old = pingPong(4) + [turn("a", "b", "New task"), turn("b", "a", "Started")]
        expect(ChatLoopDetector.detect(old) == nil, "a loop that already ended gives no warning")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
