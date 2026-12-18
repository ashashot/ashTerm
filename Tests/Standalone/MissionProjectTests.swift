// After swift build, from the project root on Apple silicon:
// export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
// tmp=$(mktemp -d)
// out=.build/out/Products/Debug
// { echo 'import Foundation'; echo 'import AshCore'; sed -n '/^private struct MissionProject:/,/^}/p' Sources/AshTermApp/Views/ProjectsSection.swift; cat Tests/Standalone/MissionProjectTests.swift; } > "$tmp/MissionCheck.swift"
// swiftc -parse-as-library -I "$out" -I "$out/include" -target arm64-apple-macosx27.0 "$tmp/MissionCheck.swift" "$out"/libAshCore.a -framework AudioToolbox -framework CoreAudio -lcompression -Xlinker -dead_strip -o "$tmp/missioncheck" && "$tmp/missioncheck"
// Compile after MissionProject in the same file with Foundation and AshCore imported.
@main struct MissionProjectTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Metadata is written only into a project that exists (ProjectAvailability).
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let node = ProjectNode(name: "Project", path: root.path, kind: .project(.git), children: [], lastClaudeUse: nil)
        func snapshot() -> MissionProject { MissionProject(node: node, roster: Roster(), history: ProjectSpend.History([]), since: .distantPast) }
        precondition(snapshot().tasks.isEmpty && !snapshot().overBudget)
        try ProjectState(monthlyBudgetUSD: 20, note: .init(text: "Testing", author: "lead")).save(project: root.path)
        try ProjectTaskStore.save(ProjectTask(title: "Waiting", status: .blocked), project: root.path,
                                  roster: Roster(), caller: nil, creating: true)
        let project = snapshot()
        precondition(project.blocked.map(\.title) == ["Waiting"] && project.budget == 20)
        precondition(project.status == "Testing" && project.taskError == nil)
        let agent = RoomAgent(name: "dev", roleID: "dev", presetID: "cli", directory: root.path, sessionID: "live")
        let roster = Roster(agents: [agent])
        let task = ProjectTask(title: "Implement", agentID: agent.id, status: .inProgress)
        try ProjectTaskStore.save(task, project: root.path, roster: roster, caller: nil, creating: true)
        let active = MissionProject(node: node, roster: roster, history: ProjectSpend.History([]), since: .distantPast)
        precondition(active.unattended(roster: roster, running: ["live"]).isEmpty)
        precondition(active.unattended(roster: roster, running: ["other"]).map(\.id) == [task.id])
        let now = Date().addingTimeInterval(700)
        precondition(active.quietTasks(lastActivity: [agent.id: now.addingTimeInterval(-600)], now: now).count == 1)
        precondition(active.quietTasks(lastActivity: [agent.id: now.addingTimeInterval(-599)], now: now).isEmpty)
        precondition(active.quietTasks(lastActivity: [:], now: now).isEmpty)
        precondition(snapshot().unattended(roster: Roster(), running: []).count == 1)
        try Data("invalid".utf8).write(to: ProjectTaskStore.url(for: root.path))
        precondition(snapshot().taskError != nil)
    }
}
