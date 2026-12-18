import SwiftUI

struct ProjectTasksView: View {
    let projectPath: String
    /// The task a tapped notification is about.
    var revealedTask: String?
    @Environment(RemoteModel.self) private var model
    @State private var tasks: [API.ProjectTask]?
    @State private var error: String?
    @State private var creating = false
    @State private var generation = 0
    @State private var expanded: Set<String> = []

    private var project: API.Project? {
        model.state?.projects.first { $0.path == projectPath }
    }

    /// Changes when the revealed task can be shown, not with every refresh.
    private var loadedTask: String? {
        tasks?.contains { $0.id == revealedTask } == true ? revealedTask : nil
    }

    var body: some View {
        ScrollViewReader { proxy in
            list.onChange(of: loadedTask, initial: true) {
                guard let loadedTask else { return }
                Task {
                    // The list has no rows to scroll to until the screen has been pushed.
                    try? await Task.sleep(for: .milliseconds(500))
                    withAnimation { proxy.scrollTo(loadedTask, anchor: .top) }
                    // A row unfolds only once it is on the screen.
                    try? await Task.sleep(for: .milliseconds(400))
                    withAnimation { _ = expanded.insert(loadedTask) }
                }
            }
        }
    }

    private var list: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Button("Try Again") { Task { await load() } }
            }
            if let tasks, let project {
                if tasks.isEmpty && error == nil {
                    ContentUnavailableView("No tasks yet", systemImage: "checklist",
                                           description: Text("Tap + to create a task for this project."))
                }
                ForEach(tasks) { task in
                    MobileTaskRow(task: task, project: project, isExpanded: Binding(
                        get: { expanded.contains(task.id) },
                        set: { if $0 { expanded.insert(task.id) } else { expanded.remove(task.id) } }
                    ))
                }
            } else if model.state != nil && project == nil {
                ContentUnavailableView("Project unavailable", systemImage: "folder.badge.questionmark",
                                       description: Text("Open this project in ashTerm on your Mac."))
            } else if error == nil {
                ProgressView("Loading tasks…")
            }
        }
        .navigationTitle("Tasks")
        .toolbar {
            Button("New Task", systemImage: "plus") { creating = true }
                .disabled(project == nil || tasks == nil)
        }
        .refreshable { await load() }
        .task(id: projectPath) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .sheet(isPresented: $creating) {
            if let project {
                NewMobileTaskView(project: project) {
                    creating = false
                    Task { await load() }
                }
            }
        }
    }

    private func load() async {
        guard let client = model.client else { return }
        generation += 1
        let ticket = generation
        do {
            let items = try await client.tasks(project: projectPath)
            guard ticket == generation, !Task.isCancelled else { return }
            tasks = items.sorted {
                if ($0.status == "done") != ($1.status == "done") { return $1.status == "done" }
                return $0.updatedAt > $1.updatedAt
            }
            error = nil
        } catch {
            guard ticket == generation, !Task.isCancelled else { return }
            if case APIError.server(404, _) = error {
                self.error = "Tasks unavailable. Check the project and update ashTerm on your Mac."
            } else {
                self.error = error.localizedDescription
            }
            model.handle(error)
        }
    }
}

private struct MobileTaskRow: View {
    let task: API.ProjectTask
    let project: API.Project
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text(task.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                if !task.description.isEmpty { Text(task.description) }
                if let revision = task.revisions?.last {
                    if let previous = revision.previousResult {
                        Text("Previous result").font(.headline)
                        Text(previous)
                    }
                    Text("Requested changes").font(.headline)
                    Text(revision.request)
                }
                if let result = task.result {
                    Text("Result").font(.headline)
                    Text(result)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(task.title).font(.headline)
                HStack {
                    Pill(text: task.statusLabel, kind: task.status == "blocked" ? .attention :
                         task.status == "inProgress" ? .working : .plain)
                    Text(task.updatedAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if let room = project.rooms.first(where: { $0.id == task.roomID }) {
                        Text(room.name)
                    }
                    Label(project.agents.first(where: { $0.id == task.agentID })?.name ?? "Unassigned",
                          systemImage: "person")
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }
}

private struct NewMobileTaskView: View {
    let project: API.Project
    let onCreated: () -> Void
    @Environment(RemoteModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var roomID: String?
    @State private var assignee = Assignee.automatic
    @State private var saving = false
    @State private var error: String?

    private enum Assignee: Hashable {
        case automatic, nobody
        case agent(String)
    }

    private var agents: [API.Agent] {
        project.agents.filter { roomID == nil || $0.roomID == roomID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(project.name) {
                    TextField("Title", text: $title, axis: .vertical)
                    TextField("Description", text: $details, axis: .vertical).lineLimit(3...10)
                }
                Section {
                    Picker("Room", selection: $roomID) {
                        Text("Whole project").tag(String?.none)
                        ForEach(project.rooms) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .onChange(of: roomID) {
                        if case .agent(let id) = assignee, !agents.contains(where: { $0.id == id }) { assignee = .automatic }
                    }
                    Picker("Assignee", selection: $assignee) {
                        Text("Automatic").tag(Assignee.automatic)
                        Text("Nobody").tag(Assignee.nobody)
                        ForEach(agents) { Text($0.name).tag(Assignee.agent($0.id)) }
                    }
                } footer: {
                    Text("Automatic uses the project’s assignment settings on your Mac. With Nobody the task waits until you choose an agent.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("New Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { Task { await save() } }
                        .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func save() async {
        guard !saving, let client = model.client else { return }
        saving = true
        defer { saving = false }
        let agentID: String? = if case .agent(let id) = assignee { id } else { nil }
        do {
            let id = try await client.createTask(.init(project: project.path, title: title,
                                                       description: details, roomID: roomID, agentID: agentID,
                                                       staysUnassigned: assignee == .nobody ? true : nil))
            onCreated()
            model.show("Created task \(id)")
        } catch {
            self.error = error.localizedDescription
            model.handle(error)
        }
    }
}
