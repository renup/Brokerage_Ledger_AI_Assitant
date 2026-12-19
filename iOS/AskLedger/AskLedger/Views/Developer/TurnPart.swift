import Foundation

// One request of a multi-request message, with the lookups that ran for it
struct TurnPart: Equatable, Identifiable {
    let position: Int
    let route: String
    let answeredByFixedSentence: Bool
    var steps: [TurnStep]
    var id: Int { position }
}

enum TurnParts {
    // Groups a turn's steps by its "part" markers: a marker starts a part, and the lookups after it, up to the next
    // marker, belong to it. Steps before the first marker belong to no part.
    static func parts(in steps: [TurnStep]) -> [TurnPart] {
        // On the same millisecond a marker goes first, so its lookup is not left without a part
        let ordered = steps.sorted { ($0.startedAtMilliseconds, $0.name == "part" ? 0 : 1) < ($1.startedAtMilliseconds, $1.name == "part" ? 0 : 1) }
        var parts: [TurnPart] = []
        for step in ordered {
            if step.name == "part" {
                parts.append(TurnPart(position: step.partPosition ?? parts.count, route: step.partRoute ?? "", answeredByFixedSentence: step.answerByFixedSentence, steps: []))
            } else if !parts.isEmpty, step.name.hasPrefix("tool:") {
                parts[parts.count - 1].steps.append(step)
            }
        }
        return parts
    }
}
