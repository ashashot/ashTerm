import Foundation
import Testing
@testable import AshCore

@Suite("Notification policy")
struct NotificationPolicyTests {
    let start = Date(timeIntervalSince1970: 1000)

    @Test func theMasterSwitchAndCategoriesFilter() {
        var settings = NotificationSettings(isEnabled: true, categories: [.taskBlocked])
        #expect(settings.allows(.taskBlocked))
        #expect(!settings.allows(.budget))
        settings.isEnabled = false
        #expect(!settings.allows(.taskBlocked))
    }

    @Test func eachChannelHasItsOwnSwitches() {
        var values = NotificationSettings.defaults { _ in nil }
        func allowed(_ category: NotificationCategory, _ channel: NotificationChannel) -> Bool {
            NotificationSettings(channel: channel) { values[$0] ?? false }.allows(category)
        }
        for category in NotificationCategory.allCases {
            #expect(allowed(category, .mac))
            #expect(allowed(category, .phone) == category.channels.contains(.phone))
        }
        values[NotificationCategory.taskCompleted.key(on: .phone)] = false
        #expect(allowed(.taskCompleted, .mac) && !allowed(.taskCompleted, .phone))
        #expect(allowed(.taskBlocked, .phone))
        values[NotificationChannel.mac.enabledKey] = false
        #expect(!allowed(.taskCompleted, .mac) && allowed(.taskBlocked, .phone))
    }

    @Test func everySwitchHasItsOwnKey() {
        let keys = NotificationChannel.allCases.flatMap { channel in
            [channel.enabledKey] + NotificationCategory.allCases.map { $0.key(on: channel) }
        }
        #expect(Set(keys).count == keys.count)
        // A new switch must not reuse the key of a retired one.
        #expect(Set(NotificationCategory.allCases.compactMap(\.formerKey)).isDisjoint(with: keys))
    }

    @Test func splitSwitchesKeepTheFormerChoiceOnTheMac() {
        let values = NotificationSettings.defaults { ["notifyCritical": false, "notifyAttention": true][$0] }
        #expect(values["notifyTaskBlocked"] == false && values["notifyAgentFailure"] == false)
        #expect(values["notifyInputRequest"] == true && values["notifyAgentMessage"] == true)
        #expect(values["notifyBudget"] == true)
        // The phone ignored the Mac's switches before, so it keeps getting everything.
        #expect(values["notifyTaskBlockedPhone"] == true)
    }

    @Test func announcesOnlyNewDoneAndBlockedTasks() {
        var transitions = TaskTransitions()
        var old = ProjectTask(title: "Old", status: .done)
        var task = ProjectTask(title: "New")
        #expect(!transitions.hasBaseline)
        #expect(transitions.update([old, task]).isEmpty)
        #expect(transitions.hasBaseline)

        task.status = .blocked
        #expect(transitions.update([old, task]).map(\.id) == [task.id])
        #expect(transitions.update([old, task]).isEmpty)
        task.status = .done
        #expect(transitions.update([old, task]).map(\.id) == [task.id])

        // Reopened and finished again is a new completion.
        old.status = .todo
        #expect(transitions.update([old, task]).isEmpty)
        old.status = .done
        #expect(transitions.update([old, task]).map(\.id) == [old.id])

        let review = ProjectTask(title: "Created blocked", status: .blocked)
        #expect(transitions.update([old, task, review]).map(\.id) == [review.id])
    }

    @Test func anEmptyProjectStillHasABaseline() {
        var transitions = TaskTransitions()
        #expect(transitions.update([]).isEmpty)
        #expect(transitions.update([ProjectTask(title: "Quick", status: .done)]).count == 1)
    }

    @Test func distinguishesCreationsFromEveryStatusChangeOfAnExistingTask() {
        var transitions = TaskTransitions()
        var task = ProjectTask(title: "Travel")
        #expect(transitions.updateChanges([task]).isEmpty)

        task.title = "Renamed"
        #expect(transitions.updateChanges([task]).isEmpty)
        var previous = task.status
        for status in [ProjectTask.Status.inProgress, .blocked, .done, .todo] {
            task.status = status
            let changes = transitions.updateChanges([task])
            #expect(changes.map(\.task) == [task])
            #expect(changes.first?.previousStatus == previous)
            let expected: NotificationCategory = switch status {
            case .done: .taskCompleted
            case .blocked: .taskBlocked
            case .todo, .inProgress: .taskStatusChanged
            }
            #expect(changes.first?.category == expected)
            #expect(transitions.updateChanges([task]).isEmpty)
            previous = status
        }

        let blocked = ProjectTask(title: "Created blocked", status: .blocked)
        let done = ProjectTask(title: "Created done", status: .done)
        let todo = ProjectTask(title: "Created to do")
        let changes = transitions.updateChanges([task, blocked, done, todo])
        #expect(changes.allSatisfy { $0.previousStatus == nil })
        #expect(changes.map(\.category) == [.taskBlocked, .taskCompleted, nil])
        #expect(transitions.updateChanges([task]).isEmpty)
    }

    @Test func oneWaitIsAnnouncedOnce() {
        var ledger = AttentionLedger()
        func announce(after: TimeInterval) -> Bool { ledger.announce("s", at: start.addingTimeInterval(after)) }
        let first = announce(after: 0), repeated = announce(after: 0)
        #expect(first && !repeated)
        ledger.keep([], at: start.addingTimeInterval(2))
        let flicker = announce(after: 3)
        #expect(!flicker)
        ledger.keep(["s"], at: start.addingTimeInterval(60))
        let stillWaiting = announce(after: 60)
        #expect(!stillWaiting)
        ledger.keep([], at: start.addingTimeInterval(70))
        let nextQuestion = announce(after: 70)
        #expect(nextQuestion)
    }

    @Test func anAnswerMakesTheNextRequestNew() {
        var ledger = AttentionLedger()
        func announce(_ id: String, after: TimeInterval) -> Bool { ledger.announce(id, at: start.addingTimeInterval(after)) }
        let first = announce("s", after: 0), other = announce("o", after: 0)
        ledger.answer("s", at: start.addingTimeInterval(1))
        // The old menu is still on the screen.
        let redrawing = announce("s", after: 2)
        let next = announce("s", after: 3), untouched = announce("o", after: 3)
        #expect(first && other && !redrawing && next && !untouched)
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, -1, 101, 1e300])
    func ignoresImpossibleReadings(used: Double) {
        var alerts = UsageAlerts()
        let warned = alerts.shouldWarn("a", usedPercent: used, resetsAt: nil, threshold: 75, at: start)
        #expect(!warned)
    }

    @Test func quotaWarnsAtTheThresholdAndAfterAReset() {
        var alerts = UsageAlerts()
        let reset = start.addingTimeInterval(100)
        func warn(_ used: Double, reset: Date?, after: TimeInterval = 0, threshold: Int = 90) -> Bool {
            alerts.shouldWarn("claude:5h", usedPercent: used, resetsAt: reset, threshold: threshold,
                              at: start.addingTimeInterval(after))
        }
        let results = [
            warn(89.9, reset: reset),
            warn(90, reset: reset),
            // A reset time that drifts by seconds is the same window.
            warn(95, reset: reset.addingTimeInterval(3)),
            // Stale reading of a window that is over.
            warn(95, reset: reset, after: 100),
            warn(95, reset: reset.addingTimeInterval(500), after: 101),
            warn(10, reset: nil, after: 102),
            warn(91, reset: nil, after: 103),
            warn(91, reset: nil, after: 9999),
        ]
        #expect(results == [false, true, false, false, true, false, true, false])
    }

    @Test func theThresholdStaysInItsRange() {
        var alerts = UsageAlerts()
        func warn(_ key: String, _ used: Double, threshold: Int) -> Bool {
            alerts.shouldWarn(key, usedPercent: used, resetsAt: nil, threshold: threshold, at: start)
        }
        let below = warn("a", 74, threshold: 0), lowest = warn("a", 75, threshold: 0)
        let highest = warn("b", 100, threshold: 500)
        #expect(!below && lowest && highest)
    }

    @Test(arguments: [
        ("claude", true), ("cd '/a b' && FOO=1 claude --resume x", true), ("/opt/bin/codex", true),
        ("'gemini'", true), ("git log --grep claude", false), ("cat claude.md", false), ("", false),
    ])
    func recognisesAgentCommands(command: String, expected: Bool) {
        #expect(AgentFailure.startsAgent(command) == expected)
    }

    @Test func onlyUnexpectedExitsAreCrashes() {
        for code in [nil, 0, 129, 130, 143] as [Int?] { #expect(!AgentFailure.isCrash(exitCode: code)) }
        for code in [1, 134, 137, 139] { #expect(AgentFailure.isCrash(exitCode: code)) }
    }
}
