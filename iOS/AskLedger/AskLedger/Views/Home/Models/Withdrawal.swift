import Foundation

// A withdrawal as the ledger reports it (GET /me/withdrawals)
struct Withdrawal: Decodable, Identifiable, Equatable {
    let id: Int
    // Dollars. Decimal, not Double, so money never picks up rounding errors.
    let amount: Decimal
    let bank: String
    let status: String
    // "day 2 of 3" is businessDay 2, totalDays 3
    let businessDay: Int
    let totalDays: Int
    
    enum CodingKeys: String, CodingKey {
        case id
        case amount
        case bank
        case status
        case businessDay = "business_day"
        case totalDays = "total_days"
    }
}
