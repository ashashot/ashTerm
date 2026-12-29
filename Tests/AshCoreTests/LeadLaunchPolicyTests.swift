import Foundation
import Testing
@testable import AshCore

@Suite struct LeadLaunchPolicyTests {
    private func enabled(_ change: (inout LeadLaunchPolicy) -> Void = { _ in }) -> LeadLaunchPolicy {
        var policy = LeadLaunchPolicy()
        policy.isEnabled = true
        change(&policy)
        return policy
    }

    @Test func pauseRequiresSeparatePermissionAndActiveLeadership() throws {
        var room = Room(name: "Dev")
        let lead = RoomAgent(name: "lead", roleID: "dev", presetID: "codex", directory: ".", roomID: room.id)
        room.leadID = lead.id
        var peer = RoomAgent(name: "peer", roleID: "dev", presetID: "codex", directory: ".", roomID: room.id)
        peer.isPaused = true
        let other = Room(name: "Other")
        let outsider = RoomAgent(name: "outside", roleID: "dev", presetID: "codex", directory: ".", roomID: other.id)
        var roster = Roster(rooms: [room, other], agents: [lead, peer, outsider])
        var policy = try JSONDecoder().decode(LeadLaunchPolicy.self, from: JSONEncoder().encode(enabled()))
        #expect(throws: (any Error).self) { try policy.pauseTarget(named: "peer", caller: lead, roster: roster) }
        policy.canPauseAgents = true
        #expect(try policy.pauseTarget(named: "peer", caller: lead, roster: roster).id == peer.id)
        #expect(throws: (any Error).self) { try policy.pauseTarget(named: "outside", caller: lead, roster: roster) }
        #expect(throws: (any Error).self) { try policy.pauseTarget(named: "lead", caller: lead, roster: roster) }
        roster.agents[1].isPaused = false
        #expect(throws: (any Error).self) { try policy.pauseTarget(named: "lead", caller: peer, roster: roster) }
        roster.rooms[0].isPaused = true
        #expect(throws: (any Error).self) { try policy.pauseTarget(named: "peer", caller: lead, roster: roster) }
    }

    @Test func offUntilTurnedOn() {
        #expect(LeadLaunchPolicy().refusal(program: "claude", role: "qa", running: 0) != nil)
        #expect(enabled().refusal(program: "claude", role: "qa", running: 1) == nil)
    }

    @Test func theLimitCountsRunningAgents() {
        let policy = enabled { $0.maxRunning = 2 }
        #expect(policy.refusal(role: "qa", running: 1) == nil)
        #expect(policy.refusal(role: "qa", running: 2) != nil)
        #expect(policy.refusal(role: "qa", running: 3) != nil)
        #expect(enabled { $0.maxRunning = 1000 }.refusal(role: "qa", running: 20) != nil)
    }

    @Test func onlyChosenProgramsAndRoles() {
        let policy = enabled { $0.programs = ["codex"]; $0.roles = ["qa"] }
        #expect(policy.refusal(program: "codex", role: "qa", running: 0) == nil)
        #expect(policy.refusal(program: "claude", role: "qa", running: 0) != nil)
        #expect(policy.refusal(program: "codex", role: "backend", running: 0) != nil)
    }

    @Test(arguments: ["claude-skip-permissions", "codex-full-access"])
    func neverWithoutPermissions(program: String) {
        let policy = enabled { $0.programs.insert(program) }
        #expect(policy.refusal(program: program, role: "qa", running: 0) != nil)
        #expect(!policy.allowedPrograms.contains(program))
    }

    @Test func savedPerRoomAndOffWhenUnreadable() throws {
        let name = "ashterm-lead-launch-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let policy = enabled { $0.maxRunning = 7; $0.roles = ["qa"] }
        try policy.save("/p", room: "a", to: defaults)
        #expect(LeadLaunchPolicy.load("/p", room: "a", from: defaults) == policy)
        #expect(!LeadLaunchPolicy.load("/p", room: "b", from: defaults).isEnabled)
        defaults.set(Data("{".utf8), forKey: LeadLaunchPolicy.key("/p", room: "a"))
        #expect(!LeadLaunchPolicy.load("/p", room: "a", from: defaults).isEnabled)
    }
}
