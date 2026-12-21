import Foundation

// One brokerage account as the ledger reports it (GET /me/accounts)
struct Account: Decodable, Equatable, Identifiable {
    let id: Int
    // e.g. "Roth IRA"
    let type: String
    let numberLast4: String
    // Dollars. Decimal, not Double, so money never picks up rounding errors.
    let cashBalance: Decimal
    let status: String

    enum CodingKeys: String, CodingKey {
        case cashBalance = "cash_balance"
        case id
        case numberLast4 = "number_last4"
        case status
        case type
    }
}
