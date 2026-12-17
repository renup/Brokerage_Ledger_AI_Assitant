import SwiftUI

// A small coloured label for how a turn ended: green answered, orange stopped by the guard, red error
struct OutcomeBadge: View {
    let outcome: TurnOutcome
    
    private var label: String {
        switch outcome {
        case .error: return "Error"
        case .answered: return "Answered"
        case .stoppedByGuard: return "Stopped by guard"
        case .other: return "Other"
        }
    }
    
    private var color: Color {
        switch outcome {
        case .error: return .red
        case .answered: return .green
        case .stoppedByGuard: return .orange
        case .other: return .gray
        }
    }
    
    var body: some View {
        Text(label)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
