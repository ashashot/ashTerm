import SwiftUI

/// The paired Mac: its name, address and connection, and a way to unpair.
struct MacView: View {
    @Environment(RemoteModel.self) private var model
    @State private var confirmUnpair = false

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
            .confirmationDialog("Unpair from this Mac?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) { model.unpair() }
            } message: {
                Text("You will need to scan the QR code again to reconnect.")
            }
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
