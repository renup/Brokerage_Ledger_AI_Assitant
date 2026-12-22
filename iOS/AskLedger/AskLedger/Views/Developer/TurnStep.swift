import Foundation

// One timed step of a turn: the router, a lookup, the first word, the answer guard.
// Only the facts the timeline shows; the server's "attributes" hold more.
struct TurnStep: Decodable, Equatable, Identifiable {
    // The server's name for it: "route", "tool:get_accounts", "first_word", "answer_guard"
    let name: String
    let startedAtMilliseconds: Int
    let durationMilliseconds: Int
    // The step ran and failed (a lookup that returned an error)
    let failed: Bool
    // Why the answer guard stopped the answer; nil for every other step
    let stoppedBecause: String?
    // Only on a "part" marker: where the part sits in the message (0 is the first), its route words, and whether a
    // fixed sentence answered it with no model call
    let partPosition: Int?
    let partRoute: String?
    let answerByFixedSentence: Bool
    // Only on a model call: what it would cost on the production model. Nil for every other step.
    let estimatedCostDollars: Double?
    // Two steps can share a name (two lookups of the same tool), so the start time is part of the identity
    var id: String { "\(name)@\(startedAtMilliseconds)" }
    
    // The server's "attributes" is free-form JSON; we only read the two keys the timeline uses
    private struct Attributes: Decodable {
        let error: Bool?
        let stoppedBecause: String?
        let position: Int?
        let route: String?
        let fixedReply: Bool?
        
        enum CodingKeys: String, CodingKey {
            case error, position, route
            case stoppedBecause = "stopped_because"
            case fixedReply = "fixed_reply"
        }
    }
    
    enum CodingKeys: String, CodingKey {
        case name
        case startedAtMilliseconds = "started_at_ms"
        case durationMilliseconds = "duration_ms"
        case attributes
        case estimatedCostDollars = "estimated_cost_usd"
    }
    
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decode(String.self, forKey: .name)
        self.startedAtMilliseconds = try container.decode(Int.self, forKey: .startedAtMilliseconds)
        self.durationMilliseconds = try container.decode(Int.self, forKey: .durationMilliseconds)
        let attributes = try container.decodeIfPresent(Attributes.self, forKey: .attributes)
        self.failed = attributes?.error ?? false
        self.stoppedBecause = attributes?.stoppedBecause
        self.partPosition = attributes?.position
        self.partRoute = attributes?.route
        self.answerByFixedSentence = attributes?.fixedReply ?? false
        self.estimatedCostDollars = try container.decodeIfPresent(Double.self, forKey: .estimatedCostDollars)
    }
    
    // What the timeline calls it
    var title: String {
        switch name {
        case "route": return "Router"
        case "first_word": return "First Word"
        case "answer_guard": return "Answer Guard"
        case "part": return "Part \((partPosition ?? 0) + 1)"
        case let tool where tool.hasPrefix("tool:"): return "Lookup: \(tool.dropFirst(5))"
        case let call where call.hasPrefix("model:"): return "Model: \(call.dropFirst(6))"
        default: return name
        }
    }
    
}
