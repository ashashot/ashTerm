import Foundation
import Observation
import UIKit

/// The app's state: the pairing, the Mac's last known state and the connection.
/// Views poll through it while they are on screen, as the web remote does.
@MainActor @Observable
final class RemoteModel {
    enum Connection: Equatable {
        case connecting
        case online
        case offline(String)
    }

    private(set) var pairing: Pairing?
    private(set) var state: API.State?
    private(set) var connection: Connection = .connecting
    /// A short message shown over the content, like the web remote's toast.
    var toast: String?

    init(pairing: Pairing? = PairingStore.load()) {
        self.pairing = pairing
        #if DEBUG
        // Simulators have no camera: `ASHTERM_PAIRING_LINK` pairs a debug build at launch.
        if let link = ProcessInfo.processInfo.environment["ASHTERM_PAIRING_LINK"], let debug = Pairing(link: link) {
            self.pairing = debug
        }
        #endif
    }

    var client: APIClient? {
        pairing.map { APIClient(pairing: $0, device: UIDevice.current.model) }
    }

    var waitingCount: Int { state?.approvals.count ?? 0 }

    // MARK: Pairing

    /// Checks the link against the Mac before keeping it, so a stale QR code is caught at once.
    func pair(with pairing: Pairing) async throws {
        let client = APIClient(pairing: pairing, device: UIDevice.current.model)
        let state = try await client.state()
        PairingStore.save(pairing)
        self.pairing = pairing
        self.state = state
        connection = .online
    }

    func unpair() {
        PairingStore.clear()
        pairing = nil
        state = nil
        connection = .connecting
    }

    // MARK: Polling

    /// Refreshes the state every few seconds while the caller's task lives.
    func pollState(every interval: Duration = .seconds(2.5)) async {
        while !Task.isCancelled {
            await refreshState()
            try? await Task.sleep(for: interval)
        }
    }

    func refreshState() async {
        guard let client else { return }
        do {
            let state = try await client.state()
            if state != self.state { self.state = state }
            connection = .online
        } catch {
            handle(error)
        }
    }

    // MARK: Actions

    func answer(_ approval: API.Approval, approve: Bool) async {
        guard let client else { return }
        do {
            state = try await client.answer(API.ApprovalRequest(sessionID: approval.sessionID, approve: approve))
            connection = .online
            show(approve ? "Approved" : "Rejected")
        } catch {
            handle(error, announce: true)
            await refreshState()
        }
    }

    /// Records a failed call: a lost pairing sends the user back to pairing, anything else shows offline.
    func handle(_ error: Error, announce: Bool = false) {
        if error is CancellationError { return }
        switch error as? APIError {
        case .notPaired?:
            unpair()
            show(APIError.notPaired.localizedDescription)
        case .offline(let reason)?:
            connection = .offline(reason)
            if announce { show(reason) }
        default:
            if announce { show(error.localizedDescription) }
        }
    }

    func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if toast == message { toast = nil }
        }
    }
}
