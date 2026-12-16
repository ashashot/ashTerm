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
        defer { try? FileManager.default.removeItem(at: root) }
        let node = ProjectNode(name: "Project", path: root.path, kind: .project(.git), children: [], lastClaudeUse: nil)
        func snapshot() -> MissionProject { MissionProject(node: node, roster: Roster(), records: [], since: .distantPast) }
        precondition(snapshot().tasks.isEmpty && !snapshot().overBudget)
        try ProjectState(monthlyBudgetUSD: 20, note: .init(text: "Testing", author: "lead")).save(project: root.path)
        try ProjectTaskStore.save(ProjectTask(title: "Waiting", status: .blocked), project: root.path,
                                  roster: Roster(), caller: nil, creating: true)
        let project = snapshot()
        precondition(project.blocked.map(\.title) == ["Waiting"] && project.budget == 20)
        precondition(project.status == "Testing" && project.taskError == nil)
        try Data("invalid".utf8).write(to: ProjectTaskStore.url(for: root.path))
        precondition(snapshot().taskError != nil)
    }
}
