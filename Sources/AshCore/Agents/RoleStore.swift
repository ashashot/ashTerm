import Foundation

/// The user's roles on top of the built-in ones. Only their own roles and their edits of the
/// built-in roles are stored, so untouched built-in roles keep improving with the app.
public struct RoleStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Built-in roles (with the user's edits) first, then the user's own in the order added.
    public func all() -> [AgentRole] {
        let saved = load()
        let byID = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let builtin = RoleCatalog.builtin.map { byID[$0.id] ?? $0 }
        return builtin + saved.filter { !Self.isBuiltin($0.id) }
    }

    /// Adds a role or replaces the one with the same id. A built-in role saved unchanged
    /// is not an edit and is not kept.
    public func save(_ role: AgentRole) throws {
        var saved = load()
        if RoleCatalog.role(id: role.id) == role {
            saved.removeAll { $0.id == role.id }
        } else if let index = saved.firstIndex(where: { $0.id == role.id }) {
            saved[index] = role
        } else {
            saved.append(role)
        }
        try write(saved)
    }

    /// Deletes the user's own role; a built-in role returns to its original text.
    public func remove(id: String) throws {
        var saved = load()
        saved.removeAll { $0.id == id }
        try write(saved)
    }

    public static func isBuiltin(_ id: String) -> Bool {
        RoleCatalog.role(id: id) != nil
    }

    /// An id for a new role made from its title; agents are named after it.
    public func freeID(for title: String) -> String {
        let taken = Set(all().map(\.id))
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = trimmed.isEmpty ? "role" : RoomStore.sanitize(trimmed)
        var id = root
        var counter = 2
        while taken.contains(id) {
            id = "\(root)-\(counter)"
            counter += 1
        }
        return id
    }

    private func load() -> [AgentRole] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([AgentRole].self, from: data)) ?? []
    }

    private func write(_ roles: [AgentRole]) throws {
        // A file we cannot read is kept aside rather than overwritten with a shorter list.
        if let data = try? Data(contentsOf: url), (try? JSONDecoder().decode([AgentRole].self, from: data)) == nil {
            let backup = url.appendingPathExtension("broken")
            try? FileManager.default.removeItem(at: backup)
            try FileManager.default.copyItem(at: url, to: backup)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(roles).write(to: url, options: .atomic)
    }
}
