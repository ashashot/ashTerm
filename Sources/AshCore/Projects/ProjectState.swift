import Foundation

/// Where a project is in its life. Chosen by the user on the project's dashboard.
public enum ProjectStage: String, Codable, Sendable, CaseIterable, Identifiable {
    case idea, design, development, testing, release

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .idea: "Idea"
        case .design: "Design"
        case .development: "Development"
        case .testing: "Testing"
        case .release: "Release"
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
    /// Whether agents of the project switch to a local model when their limits run out;
    /// on by default — the user asked for the automatic behaviour.
    public var fallsBackToLocalModel: Bool = true

    public init(stage: ProjectStage? = nil, monthlyBudgetUSD: Double? = nil, note: Note? = nil,
                fallsBackToLocalModel: Bool = true) {
        self.stage = stage
        self.monthlyBudgetUSD = monthlyBudgetUSD
        self.note = note
        self.fallsBackToLocalModel = fallsBackToLocalModel
    }

    /// A state written before the setting existed still decodes: the fallback stays on.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stage = try container.decodeIfPresent(ProjectStage.self, forKey: .stage)
        monthlyBudgetUSD = try container.decodeIfPresent(Double.self, forKey: .monthlyBudgetUSD)
        note = try container.decodeIfPresent(Note.self, forKey: .note)
        fallsBackToLocalModel = try container.decodeIfPresent(Bool.self, forKey: .fallsBackToLocalModel) ?? true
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
