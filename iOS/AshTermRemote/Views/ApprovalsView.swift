import SwiftUI

/// Agents waiting for permission, with Approve / Reject / Open.
struct ApprovalsView: View {
    @Environment(RemoteModel.self) private var model
    @State private var answering: Set<String> = []

    var body: some View {
        @Bindable var navigation = Navigation.shared
        NavigationStack(path: $navigation.approvals) {
            Group {
                if let state = model.state {
                    if state.approvals.isEmpty {
                        ContentUnavailableView("Nothing to approve", systemImage: "checkmark.shield",
                                               description: Text("Agents that ask for permission appear here."))
                    } else {
                        List(state.approvals) { approval in
                            card(approval)
                        }
                        .listRowSpacing(12)
                        .refreshable { await model.refreshState() }
                    }
                } else {
                    ConnectingView()
                }
            }
            .navigationTitle("Approvals")
            .navigationDestination(for: SessionLink.self) { link in
                SessionView(sessionID: link.id)
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionDot() } }
        }
    }

    private func card(_ approval: API.Approval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(approval.title).font(.headline)
            HStack(spacing: 4) {
                if let room = approval.room { Text(room); Text("·") }
                Text("waiting ")
                    + Text(approval.since, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(approval.question ?? "The agent is waiting for you.")
                .textSelection(.enabled)
                .padding(.vertical, 2)
            HStack(spacing: 10) {
                if approval.canAnswer {
                    Button("Approve") { answer(approval, approve: true) }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    Button("Reject", role: .destructive) { answer(approval, approve: false) }
                        .buttonStyle(.bordered)
                }
                NavigationLink(value: SessionLink(id: approval.sessionID)) {
                    Text("Open")
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .disabled(answering.contains(approval.sessionID))
        }
        .padding(.vertical, 4)
    }

    private func answer(_ approval: API.Approval, approve: Bool) {
        answering.insert(approval.sessionID)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task {
            await model.answer(approval, approve: approve)
            answering.remove(approval.sessionID)
        }
    }
}

/// Navigation value for a session screen.
struct SessionLink: Hashable {
    let id: String
}
