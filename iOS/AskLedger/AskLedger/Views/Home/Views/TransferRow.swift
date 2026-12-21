import SwiftUI

// One unfinished transfer on the Home screen: who it is with and where it stands.
// A failed one is shown in red with its error code.
struct TransferRow: View {
    let transfer: Transfer
    let askAssistant: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(statusText).font(.subheadline).foregroundStyle(transfer.status == "failed" ? .red : .secondary)
            if transfer.status == "failed" {
                // Borderless, so only the button taps and not the whole row
                Button("Fix with Ask Ledger", action: askAssistant)
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }
        }
    }

    // "Transfer in from Fidelity" or "Transfer out to Schwab"
    private var title: String {
        let preposition = transfer.direction == "in" ? "from" : "to"
        return "Transfer \(transfer.direction) \(preposition) \(transfer.otherBroker)"
    }

    private var statusText: String {
        switch transfer.status {
        case "failed": return transfer.errorCode.map { "Failed (error \($0))" } ?? "Failed"
        case "in_review": return "In review"
        case "in_progress": return "In progress"
        default: return "Requested"
        }
    }
}
