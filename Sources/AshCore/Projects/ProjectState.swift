import Foundation

/// Where a project is in its life. Chosen by the user on the project's dashboard.
public enum ProjectStage: String, Codable, Sendable, CaseIterable, Identifiable {
    case idea, design, development, testing, release

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .idea: "Идея"
        case .design: "Дизайн"
        case .development: "Разработка"
        case .testing: "Тестирование"
        case .release: "Релиз"
        }
    }
}

/// What the user and the agents say about a project, kept in `.ashterm/project.json`.
public struct ProjectState: Codable, Sendable, Equatable {
    public struct Note: Codable, Sendable, Equatable {
        public var text: String
        public var author: String
        public var date: Date

        public init(text: String, author: String, date: Date = Date()) {
            self.text = text
            self.author = author
            self.date = date
        }
    }

    public var stage: ProjectStage?
    /// Spending limit for a calendar month at API prices; `nil` for none.
    public var monthlyBudgetUSD: Double?
    /// The latest short status, written by an agent.
    public var note: Note?

    public init(stage: ProjectStage? = nil, monthlyBudgetUSD: Double? = nil, note: Note? = nil) {
        self.stage = stage
        self.monthlyBudgetUSD = monthlyBudgetUSD
        self.note = note
    }

    public static func url(for project: String) -> URL {
        RoomStore.directory(for: project).appendingPathComponent("project.json")
    }

    public static func load(project: String) -> ProjectState {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url(for: project)),
              let state = try? decoder.decode(ProjectState.self, from: data)
        else { return ProjectState() }
        return state
    }

    public func save(project: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: RoomStore.directory(for: project), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: Self.url(for: project), options: .atomic)
        RoomStore.ignoreInGit(project)
    }
}
