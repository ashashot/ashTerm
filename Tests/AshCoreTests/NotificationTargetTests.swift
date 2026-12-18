import Foundation
import Testing
@testable import AshCore

@Suite("Notification targets")
struct NotificationTargetTests {
    @Test(arguments: [
        NotificationTarget.session("s1"), .project("/p"), .task("ab12", project: "/p"), .chat("/p"), .report,
    ])
    func survivesANotification(_ target: NotificationTarget) throws {
        #expect(NotificationTarget(userInfo: target.userInfo) == target)
        // A push carries the same keys as JSON.
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(target)) as? [String: String]
        #expect(json == target.userInfo)
    }

    @Test func ignoresWhatItDoesNotKnow() {
        #expect(NotificationTarget(userInfo: nil) == nil)
        // Notifications of earlier versions held a plain string.
        #expect(NotificationTarget(userInfo: "/p") == nil)
        #expect(NotificationTarget(userInfo: ["kind": "planet"]) == nil)
    }
}
