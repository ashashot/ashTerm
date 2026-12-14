import Foundation

/// Who leads a room and who may write to whom.
extension Roster {
    public func room(of agent: RoomAgent) -> Room? {
        rooms.first { $0.id == roomID(of: agent) }
    }

    /// Whether the agent or its whole room is paused.
    public func isPaused(_ agent: RoomAgent) -> Bool {
        agent.isPaused == true || room(of: agent)?.isPaused == true
    }

    /// Agents able to act. In a fully paused room nobody is, and leadership stays as it was.
    private func candidates(in roomID: String) -> [RoomAgent] {
        let members = agents(in: roomID)
        let active = members.filter { !isPaused($0) }
        return active.isEmpty ? members : active
    }

    /// The elected or appointed lead; an agent alone in its room, or the only one not paused, leads it.
    public func lead(of roomID: String) -> RoomAgent? {
        let members = candidates(in: roomID)
        if members.count == 1 { return members[0] }
        guard let leadID = rooms.first(where: { $0.id == roomID })?.leadID else { return nil }
        return members.first { $0.id == leadID }
    }

    public func isLead(_ agent: RoomAgent) -> Bool {
        lead(of: roomID(of: agent))?.id == agent.id
    }

    /// Inside a room everyone writes to everyone; between rooms only lead to lead.
    public func canSend(from sender: RoomAgent, to recipient: RoomAgent) -> Bool {
        guard sender.id != recipient.id else { return false }
        if roomID(of: sender) == roomID(of: recipient) { return true }
        return isLead(sender) && isLead(recipient)
    }

    /// A lead matters once there are other rooms to talk to.
    public func needsElection(in roomID: String) -> Bool {
        guard let room = rooms.first(where: { $0.id == roomID }), room.isElecting != true else { return false }
        let staffed = rooms.filter { !agents(in: $0.id).isEmpty }.count
        return staffed > 1 && candidates(in: roomID).count > 1 && lead(of: roomID) == nil
    }

    public mutating func startElection(in roomID: String) {
        guard let index = rooms.firstIndex(where: { $0.id == roomID }) else { return }
        rooms[index].leadID = nil
        rooms[index].isElecting = true
        for agent in agents.indices where self.roomID(of: agents[agent]) == roomID {
            agents[agent].vote = nil
        }
    }

    public mutating func appoint(_ agent: RoomAgent) {
        guard let index = rooms.firstIndex(where: { $0.id == roomID(of: agent) }) else { return }
        rooms[index].leadID = agent.id
        rooms[index].isElecting = nil
    }

    public mutating func vote(by voterID: String, for candidateID: String) {
        guard let index = agents.firstIndex(where: { $0.id == voterID }) else { return }
        agents[index].vote = candidateID
    }

    /// Closes the election once every agent expected to vote has: the most votes win,
    /// a tie goes to the agent added first.
    /// - Returns: the new lead.
    @discardableResult
    public mutating func settleElection(in roomID: String, voters: Set<String>) -> RoomAgent? {
        guard rooms.first(where: { $0.id == roomID })?.isElecting == true else { return nil }
        let members = agents(in: roomID)
        let cast = members.filter { voters.contains($0.id) }
        guard !cast.isEmpty, cast.allSatisfy({ $0.vote != nil }) else { return nil }
        let votes = members.compactMap(\.vote)
        var winner: (agent: RoomAgent, count: Int)?
        // `members` keeps the order of adding, so the first of equals stays.
        for member in members {
            let count = votes.filter { $0 == member.id }.count
            if count > (winner?.count ?? 0) { winner = (member, count) }
        }
        guard let winner else { return nil }
        appoint(winner.agent)
        return winner.agent
    }
}
