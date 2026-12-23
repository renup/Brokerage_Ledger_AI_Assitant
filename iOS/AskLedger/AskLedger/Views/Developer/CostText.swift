import Foundation

// What a turn or a step would cost on the production model, in dollars. Turns cost fractions of a cent, so four
// decimals; anything smaller than that reads "< $0.0001", and no cost at all reads "$0".
enum CostText {
    static func shortText(dollars: Double) -> String {
        guard dollars > 0 else { return "$0" }
        guard dollars >= 0.0001 else { return "< $0.0001" }
        return String(format: "$%.4f", dollars)
    }
}
