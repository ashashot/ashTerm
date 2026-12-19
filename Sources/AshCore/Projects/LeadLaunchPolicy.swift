import Foundation

/// Whether and how far the lead of a room may start agents itself. The user sets it per room;
/// it is kept in UserDefaults, outside the project, and is off until turned on.
public struct LeadLaunchPolicy: Codable, Equatable, Sendable {
    /// Presets a lead may ever start, cloud ones first. Those that skip permissions or the
    /// sandbox are left out on purpose: only the user starts them.
    public static let programIDs = ["claude", "codex", "gemini", "antigravity", "claude-local", "codex-local"]
    public static let range = 1...20

    public var isEnabled = false
    /// Agents of the room with an open session, the lead included.
    public var maxRunning = 4
    public var programs: Set<String> = ["claude", "codex", "gemini", "antigravity"]
    /// Nil allows every role, those added later too.
    public var roles: Set<String>?

    public init() {}

    public static func key(_ project: String, room: String) -> String { "leadLaunch:\(room):\(project)" }

    /// The defaults, which allow nothing, when nothing readable is stored.
    public static func load(_ project: String, room: String, from defaults: UserDefaults = .standard) -> LeadLaunchPolicy {
        defaults.data(forKey: key(project, room: room))
            .flatMap { try? JSONDecoder().decode(LeadLaunchPolicy.self, from: $0) } ?? LeadLaunchPolicy()
    }

    public func save(_ project: String, room: String, to defaults: UserDefaults = .standard) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: Self.key(project, room: room))
    }

    public var allowedPrograms: [String] { Self.programIDs.filter(programs.contains) }

    public func allows(role: String) -> Bool { roles?.contains(role) ?? true }

    /// Why the lead may not start one more agent now, if so. `program` is nil while none is chosen.
    public func refusal(program: String? = nil, role: String, running: Int) -> String? {
        guard isEnabled else { return Self.disabled }
        guard running < min(maxRunning, Self.range.upperBound) else {
            return "\(running) agents of the room are running, the user's limit is \(maxRunning)"
        }
        guard allows(role: role) else { return "the user has not allowed the role \(role) here" }
        if let program, !allowedPrograms.contains(program) {
            return "the user has not allowed \(program) here; allowed: "
                + (allowedPrograms.isEmpty ? "none" : allowedPrograms.joined(separator: ", "))
        }
        return nil
    }

    public static let disabled = "the user has not allowed the lead of this room to start agents (Room Actions → Lead Can Launch Agents)"
}
