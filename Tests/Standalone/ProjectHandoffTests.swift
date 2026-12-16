// Run with Tests/Standalone/run.sh after building the app.
@main struct ProjectHandoffTests {
    static func main() {
        let author = RoomAgent(name: "a", roleID: "dev", presetID: "cli", worktree: true, directory: "/work/a")
        let peer = RoomAgent(name: "b", roleID: "dev", presetID: "cli", directory: "/work/b")
        var paused = RoomAgent(name: "c", roleID: "dev", presetID: "cli", directory: "/work/c")
        paused.isPaused = true
        let other = Room(name: "Other")
        let outsider = RoomAgent(name: "d", roleID: "dev", presetID: "cli", directory: "/work/d", roomID: other.id)
        let roster = Roster(rooms: [.main, other], agents: [author, peer, paused, outsider])
        var task = ProjectTask(title: String(repeating: "a", count: 200),
                               description: String(repeating: "x", count: 10_000), agentID: author.id)
        precondition(ProjectHandoff.reviewers(for: task, roster: roster).isEmpty)
        precondition(ProjectHandoff.worktreeBranch(for: task) == "task/" + task.id)
        task.status = .done
        precondition(ProjectHandoff.worktreeBranch(for: task) == nil)
        precondition(ProjectHandoff.reviewers(for: task, roster: roster) == [peer])
        let review = ProjectHandoff.review(task, by: peer, roster: roster)
        precondition(review.agentID == peer.id && review.status == .todo && review.id != task.id)
        precondition(review.description.contains(task.id) && review.description.contains(author.directory))
        precondition(review.description.count == 10_000 && review.title.count == 200)
        let tasks = (1...7).map { ProjectTask(title: "Issue \($0)", status: .blocked) }
        let brief = ProjectHandoff.brief(name: "Project", status: "Ready", tasks: tasks + [task], roster: roster)
        precondition(brief.contains("Blocked (7)") && brief.contains("+ 2 more") && brief.contains("Done (1)"))
        precondition(!brief.contains(task.description))
    }
}
