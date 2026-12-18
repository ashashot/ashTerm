import Foundation
import Testing
@testable import AshCore

@Suite struct RemoteNotificationsTests {
    @Test func startsAtTheCurrentPositionAndReturnsStableEventIDs() throws {
        var notifications = RemoteNotifications()
        notifications.append(title: "Earlier", body: "Before pairing")
        let initial = notifications.page(after: nil)
        #expect(initial.events.isEmpty)

        notifications.append(title: "Task completed", body: "Write release notes")
        notifications.append(title: "Agent is waiting", body: "Your answer is needed.")
        let page = notifications.page(after: initial.cursor)
        #expect(page.events.map(\.title) == ["Task completed", "Agent is waiting"])
        #expect(page.events.map(\.body) == ["Write release notes", "Your answer is needed."])
        #expect(Set(page.events.map(\.id)).count == 2)
        #expect(notifications.page(after: initial.cursor) == page)
        #expect(notifications.page(after: page.cursor).events.isEmpty)
        #expect(notifications.page(after: nil).events.isEmpty)

        let data = HTTPResponse.json(page).body
        #expect(try JSONDecoder().decode(RemoteNotifications.Page.self, from: data) == page)
    }

    @Test func restartsAndInvalidOrEvictedCursorsSkipRetainedEvents() {
        var notifications = RemoteNotifications(capacity: 2)
        let evicted = notifications.page(after: nil).cursor
        notifications.append(title: "1", body: "")
        let oldestValid = notifications.page(after: nil).cursor
        notifications.append(title: "2", body: "")
        notifications.append(title: "3", body: "")
        let page = notifications.page(after: oldestValid)
        #expect(page.events.map(\.title) == ["2", "3"])
        #expect(notifications.page(after: evicted) == notifications.page(after: nil))
        #expect(notifications.page(after: "invalid") == notifications.page(after: nil))

        var restarted = RemoteNotifications()
        restarted.append(title: "4", body: "")
        let reset = restarted.page(after: page.cursor)
        #expect(reset == restarted.page(after: nil))
        #expect(reset.cursor != page.cursor)
        restarted.append(title: "5", body: "")
        #expect(restarted.page(after: reset.cursor).events.map(\.title) == ["5"])
    }
}
