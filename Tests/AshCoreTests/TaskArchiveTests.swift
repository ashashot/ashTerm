import Foundation
import Testing
@testable import AshCore

@Suite struct TaskArchiveTests {
    private func tempProject() throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    private func save(_ task: ProjectTask, _ project: String, creating: Bool = false) throws -> ProjectTask {
        try ProjectTaskStore.save(task, project: project, roster: Roster(), caller: nil, creating: creating)
        return try #require(try ProjectTaskStore.load(project: project).first { $0.id == task.id })
    }

    /// A task done by a version that did not record when.
    private func legacy(updatedAt: String) throws -> ProjectTask {
        let json = #"{"id":"0000abcd","title":"Old","description":"","status":"done","createdAt":"\#(updatedAt)","updatedAt":"\#(updatedAt)"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ProjectTask.self, from: Data(json.utf8))
    }

    @Test func archivesAtExactlyTheAge() throws {
        let task = try legacy(updatedAt: "2026-01-01T00:00:00Z")
        let closed = task.updatedAt
        #expect(task.completedAt == nil)
        #expect(!task.isArchived(afterDays: 30, at: closed + 30 * 86_400 - 1))
        #expect(task.isArchived(afterDays: 30, at: closed + 30 * 86_400))
        #expect(task.isArchived(afterDays: 1, at: closed + 86_400))
        #expect(!task.isArchived(afterDays: 0, at: .distantFuture))
        #expect(task.isArchived(afterDays: 9999, at: closed + 365 * 86_400))
    }

    @Test func onlyDoneTasksAreArchived() {
        for status in ProjectTask.Status.allCases where status != .done {
            #expect(!ProjectTask(title: "T", status: status).isArchived(afterDays: 1, at: .distantFuture))
        }
    }

    @Test func theStoreRecordsEachCompletion() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        var task = try save(ProjectTask(title: "T"), project, creating: true)
        #expect(task.completedAt == nil)
        task.status = .done
        task = try save(task, project)
        let first = try #require(task.completedAt)
        #expect(first == task.updatedAt)

        task.result = "Edited later"
        #expect(try save(task, project).completedAt == first)

        task = try task.requestingChanges("Again")
        #expect(task.completedAt == nil)
        task = try save(task, project)
        #expect(task.completedAt == nil)
        task.status = .done
        #expect(try save(task, project).completedAt != nil)
        task.status = .blocked
        #expect(try save(task, project).completedAt == nil)

        #expect(try save(ProjectTask(title: "Born done", status: .done), project, creating: true).completedAt != nil)
    }

    @Test func editingALegacyTaskKeepsItsDate() throws {
        let project = try tempProject()
        defer { try? FileManager.default.removeItem(atPath: project) }
        var task = try legacy(updatedAt: "2026-01-01T00:00:00Z")
        let closed = task.updatedAt
        try FileManager.default.createDirectory(at: RoomStore.directory(for: project), withIntermediateDirectories: true)
        let json = #"[{"id":"0000abcd","title":"Old","description":"","status":"done","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}]"#
        try Data(json.utf8).write(to: ProjectTaskStore.url(for: project))
        task.title = "Renamed"
        let saved = try save(task, project)
        #expect(saved.completedAt == closed)
        #expect(saved.updatedAt > closed)
    }
}
