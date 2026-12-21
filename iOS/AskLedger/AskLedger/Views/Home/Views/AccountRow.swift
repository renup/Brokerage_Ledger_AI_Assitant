import SwiftUI

// One account on the Home screen: its type and last four digits, its status, and its cash balance
struct AccountRow: View {
    let account: Account

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(account.type).font(.headline)
                Text("•••• \(account.numberLast4)").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(account.cashBalance, format: .currency(code: "USD")).font(.headline)
                Text(account.status.capitalized).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
