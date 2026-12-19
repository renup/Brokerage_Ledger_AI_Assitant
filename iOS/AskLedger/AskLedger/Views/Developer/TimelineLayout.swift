import Foundation

// Where one step's bar sits, as fractions of the turn's width (0 to 1), so any screen width can draw it
struct TimelineBar: Equatable, Identifiable {
    let step: TurnStep
    let start: Double
    let width: Double
    var id: String { step.id }
}

// Works out the timeline of a turn. No drawing here: only arithmetic, so it can be tested exactly.
enum TimelineLayout {
    // A 13 ms lookup in a 9 second turn would be invisible, so every bar is at least this wide
    static let minimumWidth: Double = 0.01
    
    // The steps drawn as bars. "first_word" is not one: it overlaps the other steps, so it is a marker
    // (see firstWordPosition). A turn of no length has no bars.
    static func bars(for steps:[TurnStep], totalMilliseconds: Int) -> [TimelineBar] {
        guard totalMilliseconds > 0 else { return [] }
        let total = Double(totalMilliseconds)
        return steps.filter { $0.name != "first_word" && $0.name != "part" }.map {step in
            let start = min(max(Double(step.startedAtMilliseconds) / total, 0), 1)
            // Never past the right edge: a bar that starts late and runs long is cut at the end of the turn
            let width = min(max(Double(step.durationMilliseconds) / total, minimumWidth), 1 - start)
            return TimelineBar(step: step, start: start, width: width)
        }
    }
    
    // Where the customer saw the first word, as a fraction of the turn; nil if there was none (the turn
    // failed before one) or the turn has no length.
    static func firstWordPosition(in steps:[TurnStep], totalMilliseconds: Int) -> Double? {
        guard totalMilliseconds > 0, let firstword = steps.first(where: { $0.name == "first_word" }) else { return nil }
        return min(max(Double(firstword.durationMilliseconds) / Double(totalMilliseconds), 0), 1)
    }
}
