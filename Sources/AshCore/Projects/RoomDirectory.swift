import Foundation
import Synchronization

/// One room of a project as seen from outside the project: which project it lives in,
/// who leads it and how many agents it has. Found by scanning, never registered anywhere:
/// `.ashterm/room.json` of each project stays the source of truth.
public struct RoomDirectoryEntry: Sendable, Hashable, Identifiable {
    /// The lead of the room, when it has one.
    public struct Lead: Sendable, Hashable {
        public let name: String
        /// The role's ID; the app resolves its title, which may be one the user wrote.
        public let roleID: String
        public let paused: Bool
    }

    public var id: String { projectPath + "#" + roomID }
    public let projectPath: String
    /// The project's folder name — the name agents type in `ashterm msg <project>/<agent>`.
    public let projectName: String
    public let roomID: String
    public let roomName: String
    public let lead: Lead?
    public let agentCount: Int
}

/// The rooms of every project under a root, found by scanning for `.ashterm/room.json`.
/// The app already scans project folders this way (`ProjectScanner`), so discovery reuses
/// that mechanism. Results are cached for a short time because `ashterm rooms` may be
/// called often.
public enum RoomDirectory {
    public static let cacheTTL: TimeInterval = 30

    private struct Cache {
        let root: String
        let date: Date
        let entries: [RoomDirectoryEntry]
    }

    private static let cache = Mutex<Cache?>(nil)

    /// Every room under `root`, one entry per room, sorted by project then room name.
    /// - Parameters:
    ///   - root: folder to scan; projects are its descendants.
    ///   - now: when the call happens; only used to decide whether the cache is fresh.
    public static func entries(root: URL, now: Date = Date()) -> [RoomDirectoryEntry] {
        let key = root.standardizedFileURL.path
        if let cached = cache.withLock({ $0 }), cached.root == key,
           now.timeIntervalSince(cached.date) < cacheTTL {
            return cached.entries
        }
        let entries = scan(root: root)
        cache.withLock { $0 = Cache(root: key, date: now, entries: entries) }
        return entries
    }

    /// The scan itself, without the cache.
    public static func scan(root: URL) -> [RoomDirectoryEntry] {
        let nodes = ProjectScanner.scan(root: root)
        var result: [RoomDirectoryEntry] = []
        for project in nodes.flatMap(\.projectTree) where project.markers.contains(.room) {
            guard let roster = RoomStore.load(project: project.path) else { continue }
            for room in roster.rooms {
                let lead = roster.lead(of: room.id)
                result.append(RoomDirectoryEntry(
                    projectPath: project.path,
                    projectName: project.name,
                    roomID: room.id,
                    roomName: room.name,
                    lead: lead.map {
                        RoomDirectoryEntry.Lead(name: $0.name, roleID: $0.roleID, paused: roster.isPaused($0))
                    },
                    agentCount: roster.agents(in: room.id).count
                ))
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.projectName != rhs.projectName {
                return lhs.projectName.localizedStandardCompare(rhs.projectName) == .orderedAscending
            }
            return lhs.roomName.localizedStandardCompare(rhs.roomName) == .orderedAscending
        }
    }

    /// Drops the cache, so the next `entries` scans again.
    public static func invalidate() {
        cache.withLock { $0 = nil }
    }
}