import SwiftUI
import UIKit
import UserNotifications

/// The paired Mac: its name, address and connection, and a way to unpair.
struct MacView: View {
    @Environment(RemoteModel.self) private var model
    @State private var confirmUnpair = false
    @State private var limits: API.Limits?
    @State private var limitsError: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac") {
                    LabeledContent("Name", value: model.state?.mac ?? "—")
                    LabeledContent("Address", value: model.pairing?.displayHost ?? "—")
                    LabeledContent("Status") {
                        HStack(spacing: 6) {
                            ConnectionDot()
                            Text(statusText)
                        }
                    }
                    LabeledContent("Typing into sessions", value: model.state?.allowsTyping == true ? "Allowed" : "Off")
                }
                Section {
                    switch model.notificationPermission {
                    case .authorized:
                        LabeledContent("Notifications", value: "Allowed")
                    case .denied:
                        if let settings = URL(string: UIApplication.openSettingsURLString) {
                            Link("Open Notification Settings", destination: settings)
                        }
                    default:
                        Button("Enable Notifications") { Task { await model.requestNotifications() } }
                    }
                } footer: {
                    Text(model.receivesPushes
                        ? "Task updates and requests for your input arrive even when ashTerm Remote is closed."
                        : "Task updates and requests for your input arrive while ashTerm Remote is open. To get them when it is closed, add an Apple push key in ashTerm → Settings → Remote on the Mac.")
                }
                limitsSection
                if case let .offline(reason) = model.connection {
                    Section {
                        Text(reason).foregroundStyle(.secondary)
                        Button("Try Again") { Task { await model.refreshState() } }
                    }
                }
                Section {
                    Button("Unpair This Phone", role: .destructive) { confirmUnpair = true }
                } footer: {
                    Text("To lock out every paired phone, regenerate the token in ashTerm → Settings → Remote on the Mac.")
                }
            }
            .navigationTitle("Mac")
            .refreshable { await refreshLimits() }
            .task(id: scenePhase) {
                while scenePhase == .active, !Task.isCancelled {
                    await refreshLimits()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            .confirmationDialog("Unpair from this Mac?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) { model.unpair() }
            } message: {
                Text("You will need to scan the QR code again to reconnect.")
            }
        }
    }

    /// Hidden when every provider is switched off in ashTerm's settings.
    @ViewBuilder
    private var limitsSection: some View {
        if limits?.providers.isEmpty != true {
            Section("Limits remaining") {
                if let limits {
                    ForEach(limits.providers) { LimitsRow(provider: $0) }
                } else if limitsError == nil {
                    ProgressView()
                }
                if let limitsError {
                    Text(limitsError).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func refreshLimits() async {
        guard let client = model.client else { return }
        do {
            limits = try await client.limits()
            limitsError = nil
        } catch APIError.server(404, _) {
            limitsError = "Update ashTerm on your Mac to see usage limits."
        } catch {
            if error is CancellationError { return }
            limitsError = error.localizedDescription
            model.handle(error)
        }
    }

    private var statusText: String {
        switch model.connection {
        case .online: "Connected"
        case .connecting: "Connecting…"
        case .offline: "Not connected"
        }
    }
}

private struct LimitsRow: View {
    let provider: API.Limits.Provider

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(provider.name).font(.headline)
                Spacer()
                if let updatedAt = provider.updatedAt {
                    Text("Updated \(updatedAt, format: .relative(presentation: .named).locale(Locale(identifier: "en_US")))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if provider.windows.isEmpty {
                Text("No data. \(provider.hint)").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(provider.windows, id: \.label) { LimitBar(window: $0) }
        }
        .padding(.vertical, 2)
    }
}

private struct LimitBar: View {
    let window: API.Limits.Window

    private var color: Color {
        switch window.level {
        case .low: .red
        case .medium: .orange
        case .high: .green
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(window.label).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(window.remaining))%").foregroundStyle(color)
            }
            ProgressView(value: min(max(window.remaining, 0), 100), total: 100)
                .tint(color)
            if let resetsAt = window.resetsAt {
                Text("Resets \(resetsAt, format: .dateTime.month().day().hour().minute().locale(Locale(identifier: "en_US")))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}
