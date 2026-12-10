import Foundation

// Where a proposal is in its life, in the exact words the server uses (so Codable gets it for free)
enum ProposalStatus: String, Codable {
    case proposed, approved, rejected, expired, executed, failed
}

// A change the assistant has proposed but not made: "Resend transfer #7". Nothing happens until the customer approves.
// Only the fields the card needs; the server sends more (dates, kind).
struct Proposal: Decodable, Equatable, Identifiable {
    let actionId: String
    let summary: String
    let status: ProposalStatus
    // Why the change could not run (the server's {"reason": ...}); nil unless it failed
    let failureReason: String?
    // Lets SwiftUI and the view model treat the proposal like any other identified item
    var id: String { actionId }
    
    // The server's "result" is free-form JSON; we only read the "reason" inside it
    private struct Result: Decodable {
        let reason: String?
    }
    
    enum CodingKeys: String, CodingKey {
        case actionId = "action_id"
        case summary
        case status
        case result
    }
    
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.actionId = try container.decode(String.self, forKey: .actionId)
        self.summary = try container.decode(String.self, forKey: .summary)
        self.status = try container.decode(ProposalStatus.self, forKey: .status)
        // "result" is null until the change has run, and a successful run has no "reason": both become nil
        self.failureReason = try container.decodeIfPresent(Result.self, forKey: .result)?.reason
    }
}
