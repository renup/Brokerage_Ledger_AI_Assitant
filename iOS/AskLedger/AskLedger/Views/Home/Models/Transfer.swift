import Foundation

// An account transfer as the ledger reports it (GET /me/transfers)
struct Transfer: Decodable, Identifiable, Equatable {
    let id: Int
    // "in" or "out"
    let direction: String
    let otherBroker: String
    let accountType: String
    // "requested", "in_review", "in_progress", "completed" or "failed"
    let status: String
    // Only a failed transfer has one
    let errorCode: String?
    
    enum CodingKeys: String, CodingKey {
        case id
        case direction
        case otherBroker = "other_broker"
        case accountType = "account_type"
        case status
        case errorCode = "error_code"
    }

    // The question the Fix button types into the chat for a failed transfer. Only typed, never sent for the customer.
    var questionAboutFailure: String {
        let reason = errorCode.map { " with error \($0)" } ?? ""
        let direction = self.direction == "in" ? "from" : "to"
        return "My transfer \(direction) \(otherBroker) failed\(reason). What went wrong and how do I fix it?"
    }
}
