import AppKit
import AshCore
import SwiftUI

/// The Services tab of a project: what has to run for the project to work locally.
struct ProjectServicesView: View {
    let project: String
    @Environment(SessionStore.self) private var store
    @State private var suggestions: [ProjectService] = []
    @State private var editing: ProjectService?
    @State private var removing: ProjectService?

    private var controller: ServiceController { store.services }
    private var services: [ProjectService] { controller.services[project] ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                heading.padding(.bottom, DesignTokens.Spacing.xs)
                if let error = controller.errors[project] {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(DesignTokens.danger)
                }
                if services.isEmpty { empty }
                ForEach(services) { service in
                    ServiceCard(project: project, service: service, onEdit: { editing = service }, onRemove: { removing = service })
                }
                if !suggestions.isEmpty { suggestionsCard }
            }
            .padding(DesignTokens.Spacing.lg)
        }
        .task {
            while !Task.isCancelled {
                await controller.refresh(project)
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .task(id: services) {
            let (project, services) = (project, services)
            suggestions = await Task.detached(priority: .utility) {
                ServiceSuggestions.missing(from: services, in: project)
            }.value
        }
        .sheet(item: $editing) { ServiceEditor(project: project, service: $0) }
        .confirmationDialog("Delete the service?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { service in
            Button("Delete", role: .destructive) { Task { await controller.remove(service, project: project) } }
            Button("Cancel", role: .cancel) {}
        } message: { service in
            Text("“\(service.name)” is stopped if it runs and leaves the list. Its files stay.")
        }
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text("Services")
                    .font(.system(size: DesignTokens.TextSize.page, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(services.isEmpty ? "What the project needs running to work on this Mac"
                     : "\(controller.runningCount(in: project)) of \(services.count) running")
                    .font(.system(size: DesignTokens.TextSize.body))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: DesignTokens.Spacing.sm)
            Group {
                let live = services.filter { controller.state(of: $0, in: project).isLive }
                if !live.isEmpty {
                    Button("Stop all") { Task { await controller.stopAll(in: project) } }
                }
                if live.count < services.count {
                    Button("Start all") { controller.startAll(in: project) }
                        .help("Start every stopped service whose port is free")
                }
                Button("Add service") { editing = ProjectService(name: "", command: "") }
            }
            .controlSize(.large)
        }
    }

    private var empty: some View {
        DashboardCard(title: "No services yet") {
            Text("Add the commands you usually start by hand, such as a dev server, an API or a database. Then start, stop and restart them here.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var suggestionsCard: some View {
        DashboardCard(title: "Found in the project") {
            ForEach(suggestions) { suggestion in
                HStack(spacing: DesignTokens.Spacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(suggestion.name).lineLimit(1)
                        ServiceCommandLine(service: suggestion)
                    }
                    Spacer(minLength: DesignTokens.Spacing.xs)
                    Button("Add…") {
                        var service = suggestion
                        service.id = UUID().uuidString.lowercased()
                        editing = service
                    }
                    .accessibilityLabel("Add \(suggestion.name)")
                }
            }
        }
    }
}

/// `npm run dev · web`
private struct ServiceCommandLine: View {
    let service: ProjectService

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Text(service.command)
                .font(.system(size: DesignTokens.TextSize.caption, design: .monospaced))
                .truncationMode(.middle)
                .help(service.command)
            if !service.folder.isEmpty {
                Label(service.folder, systemImage: "folder")
                    .font(.system(size: DesignTokens.TextSize.caption))
                    .layoutPriority(1)
            }
        }
        .lineLimit(1)
        .foregroundStyle(.secondary)
    }
}

extension ServiceRun.State {
    var title: String {
        let language = InterfaceLanguage.current
        return switch self {
        case .stopped: language.text("Stopped")
        case .starting: language.text("Starting…")
        case .running: language.text("Running")
        case .notResponding: language.text("Not responding")
        case .stopping: language.text("Stopping…")
        case .finished: language.text("Finished")
        case .failed(let code?): language.text("Exited with code \(code)")
        case .failed(nil): language.text("Exited")
        }
    }

    var symbol: String {
        switch self {
        case .stopped: "circle.dashed"
        case .starting, .stopping: "clock"
        case .running: "checkmark.circle.fill"
        case .notResponding: "exclamationmark.circle.fill"
        case .finished: "stop.circle"
        case .failed: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .stopped, .finished: .secondary
        case .starting, .stopping: DesignTokens.Status.waiting
        case .running: DesignTokens.Status.working
        case .notResponding: DesignTokens.Status.attention
        case .failed: DesignTokens.danger
        }
    }
}

private struct ServiceCard: View {
    let project: String
    let service: ProjectService
    let onEdit: () -> Void
    let onRemove: () -> Void
    @Environment(SessionStore.self) private var store

    private var controller: ServiceController { store.services }

    var body: some View {
        let state = controller.state(of: service, in: project)
        let session = controller.session(of: service, in: project)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Text(service.name)
                            .font(.system(size: DesignTokens.TextSize.emphasizedRow, weight: .semibold))
                            .lineLimit(1)
                        Label(state.title, systemImage: state.symbol)
                            .font(.system(size: DesignTokens.TextSize.metadata))
                            .foregroundStyle(state.color)
                            .fixedSize()
                    }
                    ServiceCommandLine(service: service)
                }
                Spacer(minLength: DesignTokens.Spacing.xs)
                actions(state, session: session)
            }
            if state.isLive, let session {
                usage(session)
            }
            if controller.isPortTaken(service, in: project), let port = service.port {
                Label("Port \(String(port)) is already in use by another program.", systemImage: "exclamationmark.triangle")
                    .font(.system(size: DesignTokens.TextSize.metadata))
                    .foregroundStyle(DesignTokens.Status.attention)
            }
        }
        .padding(DesignTokens.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .dashboardCardBackground()
    }

    @ViewBuilder
    private func actions(_ state: ServiceRun.State, session: TerminalSession?) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            if let session {
                Button("Output") { store.focus(session) }
                    .help("Open the terminal the service runs in")
                    .accessibilityLabel("Output of \(service.name)")
            }
            if state.isLive {
                Button("Restart") { Task { await controller.restart(service, in: project) } }
                    .disabled(state == .stopping)
                    .accessibilityLabel("Restart \(service.name)")
                Button("Stop") { Task { await controller.stop(service, in: project) } }
                    .disabled(state == .stopping)
                    .accessibilityLabel("Stop \(service.name)")
            } else {
                Button("Start") { controller.start(service, in: project) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Start \(service.name)")
            }
            Menu {
                Button("Edit…", action: onEdit)
                Button("Delete…", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .accessibilityLabel("More actions for \(service.name)")
        }
        .fixedSize()
    }

    private func usage(_ session: TerminalSession) -> some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            ForEach(controller.openPorts(service, in: project), id: \.self) { port in
                if let domain = controller.domains[port], let host = domain.host() {
                    Link(host, destination: domain).help("Open in the browser")
                    Text("Port \(String(port))").monospacedDigit()
                } else if let url = URL(string: "http://localhost:\(port)") {
                    Link("localhost:\(String(port))", destination: url).help("Open in the browser")
                }
            }
            Text(String(format: "%.1f%% CPU", session.summary.cpuPercent) + " · " + Format.bytes(session.summary.footprintBytes))
                .monospacedDigit()
            if let started = controller.startedAt(service, in: project) {
                Text("Started \(Format.relative(started))")
            }
        }
        .font(.system(size: DesignTokens.TextSize.metadata))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// The overview's short list of services; shown once the project has any.
struct ServicesSummaryCard: View {
    let project: String
    let onOpen: () -> Void
    @Environment(SessionStore.self) private var store

    var body: some View {
        let services = store.services.services[project] ?? []
        Group {
            if !services.isEmpty {
                DashboardCard(title: "Services") {
                    ForEach(services) { service in
                        let state = store.services.state(of: service, in: project)
                        DetailRow(verbatim: service.name) {
                            Label(state.title, systemImage: state.symbol).foregroundStyle(state.color).lineLimit(1)
                        }
                    }
                    Button("Manage services", action: onOpen).buttonStyle(.link)
                }
            }
        }
    }
}

private struct ServiceEditor: View {
    let project: String
    @State var service: ProjectService
    @State private var error: String?
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var isNew: Bool { !(store.services.services[project] ?? []).contains { $0.id == service.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isNew ? "New service" : "Edit service")
                .font(.title3.weight(.semibold))
                .padding([.horizontal, .top], 20)
            Form {
                Section {
                    TextField("Name", text: $service.name, prompt: Text(verbatim: "Web"))
                    TextField("Command", text: $service.command, prompt: Text(verbatim: "npm run dev"))
                    LabeledContent("Folder") {
                        HStack {
                            TextField("Folder", text: $service.folder, prompt: Text("Project folder")).labelsHidden()
                            Button("Choose…") { chooseFolder() }
                        }
                    }
                    TextField("Port", value: $service.port, format: .number.grouping(.never), prompt: Text("Optional"))
                } footer: {
                    Text("The command has to keep running in the terminal: use “docker compose up” without -d. With a port, ashTerm also checks that the service answers. Changes apply at the next start.")
                }
            }
            .formStyle(.grouped)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(DesignTokens.danger)
                    .padding(.horizontal, 20)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(20)
        }
        .frame(width: 480)
    }

    private func save() {
        do {
            try store.services.save(service, project: project)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = URL(fileURLWithPath: project).appendingPathComponent(service.folder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let root = ExternalProject.resolve(project), path = ExternalProject.resolve(url.path)
        guard path == root || path.hasPrefix(root + "/") else {
            error = ProjectService.Invalid.folder(url.lastPathComponent).localizedDescription
            return
        }
        error = nil
        service.folder = String(path.dropFirst(root.count).drop { $0 == "/" })
    }
}
