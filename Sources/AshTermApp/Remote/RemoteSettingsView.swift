import AppKit
import AshCore
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

/// Settings → Remote: turn phone access on, pair a phone with a QR code, see who is connected.
struct RemoteSettingsView: View {
    @AppStorage(Preferences.remoteEnabled) private var enabled = false
    @AppStorage(Preferences.remoteAllowTyping) private var allowTyping = false
    @AppStorage(Preferences.remotePort) private var port = Int(RemoteAuth.defaultPort)
    @State private var remote = RemoteAccess.shared
    @State private var selectedURL = 0
    @State private var confirmingReset = false
    @State private var choosingPushKey = false

    var body: some View {
        Form {
            Section {
                Toggle("Allow control from a phone", isOn: $enabled)
                    .onChange(of: enabled) { remote.sync() }
                LabeledContent("Status") { status }
            } footer: {
                Text("ashTerm serves a small app to phones on the same Wi‑Fi: project chats, approvals and sessions. Only a phone that scanned the code below can use it.")
            }

            if enabled {
                Section("Pair a Phone") {
                    pairing
                }
                Section {
                    Toggle("Allow typing into sessions", isOn: $allowTyping)
                    TextField("Port", value: $port, format: .number.grouping(.never))
                        .onSubmit { remote.sync() }
                    HStack {
                        Spacer()
                        Button("Unpair All Phones…", role: .destructive) { confirmingReset = true }
                    }
                } header: {
                    Text("Access")
                } footer: {
                    Text("Typing gives the phone the same power as your keyboard in every session. Without it, the phone can still chat with agents and answer their approvals. Traffic on the local network is not encrypted: use trusted Wi‑Fi, or a VPN such as Tailscale to reach the Mac from outside.")
                }
                pushSection
                if !remote.devices.isEmpty {
                    Section("Recently connected") {
                        ForEach(remote.devices) { device in
                            LabeledContent(device.agent) {
                                Text("\(device.address) · \(device.lastSeen.formatted(.relative(presentation: .named)))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Unpair all phones?", isPresented: $confirmingReset) {
            Button("Unpair All", role: .destructive) { remote.regenerateToken() }
        } message: {
            Text("A new code is made; every phone has to scan it again.")
        }
    }

    private var pushSection: some View {
        Section {
            LabeledContent("Apple push key") {
                HStack {
                    Text(remote.pushKeyID ?? InterfaceLanguage.current.text("Not set")).foregroundStyle(.secondary)
                    Button("Choose…") { choosingPushKey = true }
                        .fileImporter(isPresented: $choosingPushKey,
                                      allowedContentTypes: [UTType(filenameExtension: "p8") ?? .data]) { result in
                            if case .success(let url) = result { remote.importPushKey(from: url) }
                        }
                    if remote.pushKeyID != nil {
                        Button("Remove", role: .destructive) { remote.removePushKey() }
                    }
                }
            }
            LabeledContent("Registered phones") {
                HStack {
                    Text("\(remote.pushDevices.count)").foregroundStyle(.secondary)
                    Button("Send Test Notification") { remote.sendTestPush() }
                        .disabled(remote.pushKeyID == nil || remote.pushDevices.isEmpty)
                }
            }
            if let error = remote.pushError {
                Text(error).foregroundStyle(.red)
            }
        } header: {
            Text("Push Notifications")
        } footer: {
            Text("With a key, ashTerm notifies the phone even when ashTerm Remote is closed. Titles of tasks and sessions, project folders and agents' messages to you pass through Apple. The key is kept in this Mac's Keychain.")
        }
    }

    @ViewBuilder
    private var status: some View {
        switch remote.state {
        case .stopped: Text("Off").foregroundStyle(.secondary)
        case .starting: Text("Starting…").foregroundStyle(.secondary)
        case .ready(let port): Label("Listening on port \(String(port))", systemImage: "circle.fill")
            .foregroundStyle(.green)
            .labelStyle(.titleAndIcon)
        case .failed(let message): Text(message).foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var pairing: some View {
        let urls = remote.pairingURLs
        if urls.isEmpty {
            Text("The Mac is not on a network.").foregroundStyle(.secondary)
        } else {
            let index = min(selectedURL, urls.count - 1)
            HStack(alignment: .top, spacing: 16) {
                if let image = Self.qrCode(urls[index]) {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 168, height: 168)
                        .padding(8)
                        .background(.white, in: RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Scan with the phone's camera, then in Safari choose Share → Add to Home Screen to keep it as an app.")
                        .fixedSize(horizontal: false, vertical: true)
                    Picker("Address", selection: $selectedURL) {
                        ForEach(urls.indices, id: \.self) { i in
                            Text(Self.host(of: urls[i])).tag(i)
                        }
                    }
                    Text("If the phone cannot open the .local name, pick an IP address.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Copy Link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(urls[index], forType: .string)
                    }
                }
            }
        }
    }

    private static func host(of url: String) -> String {
        URLComponents(string: url).map { "\($0.host ?? ""):\($0.port.map(String.init) ?? "")" } ?? url
    }

    static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let representation = NSCIImageRep(ciImage: output)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }
}
