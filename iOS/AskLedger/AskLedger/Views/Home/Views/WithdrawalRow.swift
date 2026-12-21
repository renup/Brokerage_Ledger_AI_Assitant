import SwiftUI

// One pending withdrawal on the Home screen: where it is going, how far along it is, and the amount
struct WithdrawalRow: View {
    let withdrawal: Withdrawal
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Withdrawal to \(withdrawal.bank)").font(.headline)
                Text("Day \(withdrawal.businessDay) of \(withdrawal.totalDays)").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Text(withdrawal.amount, format: .currency(code: "USD")).font(.headline)
        }
    }
}
