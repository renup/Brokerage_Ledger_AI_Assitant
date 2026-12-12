import Foundation

// How long a step took, in words a person reads at a glance: "13 ms" or "9.5 s"
enum DurationText {
    static func shortText(milliseconds: Int) -> String {
        guard milliseconds >= 1000 else { return "\(milliseconds) ms"}
        return String(format: "%.1f s", Double(milliseconds) / 1000)
    }
}
