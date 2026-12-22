import Foundation

// How a turn ended, in the server's own words. Anything new the server adds becomes .other
// instead of making the whole list unreadable.
enum TurnOutcome: Equatable {
    case answered, stoppedByGuard, error, other
}

// One row of the Developer mode list: a customer message the assistant answered, in brief.
// Only the fields the list shows; the server also sends the session id.
struct RecentTurn: Decodable, Equatable, Identifiable {
    let traceId: String
    // The router's groups joined by commas, e.g. "account,help"
    let route: String
    let outcome: TurnOutcome
    let totalMilliseconds: Int
    let startedAt: Date
    let question: String?
    // What the turn would cost on the production model (an estimate from the server), in US dollars
    let estimatedCostDollars: Double
    var id: String { traceId }
    
    enum CodingKeys: String, CodingKey {
        case traceId = "trace_id"
        case route, outcome, question
        case estimatedCostDollars = "estimated_cost_usd"
        case totalMilliseconds = "total_ms"
        case startedAt = "created_at"
    }
    
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.traceId = try container.decode(String.self, forKey: .traceId)
        self.route = try container.decode(String.self, forKey: .route)
        self.totalMilliseconds = try container.decode(Int.self, forKey: .totalMilliseconds)
        self.question = try container.decodeIfPresent(String.self, forKey: .question)
        // An older server sends no cost: that reads as nothing spent
        self.estimatedCostDollars = try container.decodeIfPresent(Double.self, forKey: .estimatedCostDollars) ?? 0
        
        switch try container.decode(String.self, forKey: .outcome) {
        case "answered": self.outcome = .answered
        case "stopped_by_guard": self.outcome = .stoppedByGuard
        case "error": self.outcome = .error
        default: self.outcome = .other
        }
        
        // The server's time has fractions of a second, which the default decoder cannot read
        let written = try container.decode(String.self, forKey: .startedAt)
        guard let date = ServerDate.parse(written) else {
            throw DecodingError.dataCorruptedError(forKey: .startedAt, in: container, debugDescription: "Invalid date format: \(written)")
        }
        self.startedAt = date
    }
}
