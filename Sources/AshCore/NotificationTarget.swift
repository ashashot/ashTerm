import Foundation

/// What opens when a notification is clicked, on the Mac and in ashTerm Remote.
public struct NotificationTarget: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case session, project, task, chat, report
    }

    public let kind: Kind
    /// The project folder of a project, task or chat.
    public let project: String?
    /// The session or task ID.
    public let id: String?

    private init(_ kind: Kind, project: String? = nil, id: String? = nil) {
        self.kind = kind
        self.project = project
        self.id = id
    }

    public static func session(_ id: String) -> Self { Self(.session, id: id) }
    public static func project(_ path: String) -> Self { Self(.project, project: path) }
    public static func task(_ id: String, project: String) -> Self { Self(.task, project: project, id: id) }
    public static func chat(_ project: String) -> Self { Self(.chat, project: project) }
    /// The spending report.
    public static let report = Self(.report)

    /// The form kept in a notification's `userInfo`.
    public var userInfo: [String: String] {
        var info = ["kind": kind.rawValue]
        info["project"] = project
        info["id"] = id
        return info
    }

    public init?(userInfo: Any?) {
        guard let info = userInfo as? [String: String], let kind = info["kind"].flatMap(Kind.init) else { return nil }
        self.init(kind, project: info["project"], id: info["id"])
    }
}
