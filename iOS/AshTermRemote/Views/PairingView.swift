import SwiftUI
import VisionKit

/// First run: scan the QR code from ashTerm → Settings → Remote, or paste its link.
struct PairingView: View {
    @Environment(RemoteModel.self) private var model
    @State private var scanning = false
    @State private var link = ""
    @State private var busy = false
    @State private var error: String?

    private var canScan: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "laptopcomputer.and.iphone")
                            .font(.system(size: 48))
                            .foregroundStyle(.tint)
                        Text("Pair with your Mac")
                            .font(.title2.bold())
                        Text("On the Mac open ashTerm → Settings → Remote, turn on phone access and scan the QR code.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }

                Section {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                    }
                    .disabled(!canScan || busy)
                } footer: {
                    if !canScan {
                        Text("The camera scanner is not available on this device. Paste the link instead.")
                    }
                }

                Section {
                    TextField("http://mac.local:47321/#token=…", text: $link, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.callout.monospaced())
                    Button("Connect") { connect(link) }
                        .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                } header: {
                    Text("Or paste the pairing link")
                } footer: {
                    Text("The phone and the Mac must be on the same network, or reach each other over a VPN such as Tailscale.")
                }

                if busy {
                    Section {
                        HStack { ProgressView(); Text("Connecting…").foregroundStyle(.secondary) }
                    }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("ashTerm Remote")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $scanning) {
                QRScannerSheet { code in
                    scanning = false
                    connect(code)
                }
            }
        }
    }

    private func connect(_ text: String) {
        guard let pairing = Pairing(link: text) else {
            error = "This is not an ashTerm pairing link."
            return
        }
        error = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.pair(with: pairing)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The camera, looking for a QR code; hands over the first one that reads as a pairing link.
struct QRScannerSheet: View {
    let onFound: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            QRScanner(onFound: onFound)
                .ignoresSafeArea()
                .navigationTitle("Scan the QR code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }
}

struct QRScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var done = false

        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for case let .barcode(code) in items {
                guard let text = code.payloadStringValue, Pairing(link: text) != nil else { continue }
                done = true
                scanner.stopScanning()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onFound(text)
                return
            }
        }
    }
}
