import SwiftUI

// The steps of one turn drawn as bars along a shared time axis. The first word is a vertical line across all bars.
// Where each bar sits comes from TimelineLayout; this view only draws it.
// (Named TurnTimelineView because SwiftUI already has a TimelineView.)
struct TurnTimelineView: View {
    let bars: [TimelineBar]
    let firstWordPosition: Double?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(bars) { bar in
                StepRow(bar: bar)
            }
        }
        // The first-word line is drawn over the whole stack of rows, at its share of the width
        .overlay {
            if let firstWordPosition {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(.purple)
                        .frame(width: 2)
                        .offset(x: proxy.size.width * firstWordPosition)
                }
            }
        }
    }
}

private struct StepRow: View {
    let bar: TimelineBar
    
    // Red when the step failed, orange for the guard, blue otherwise
    private var color: Color {
        if bar.step.failed {
            return .red
        }
        if bar.step.name == "answer_guard" { return .orange }
        return .blue
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(bar.step.title)
                    .font(.subheadline)
                Spacer()
                // A model call also shows what it would cost on the production model
                if let cost = bar.step.estimatedCostDollars {
                    Text(CostText.shortText(dollars: cost))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(DurationText.shortText(milliseconds: bar.step.durationMilliseconds))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let reason = bar.step.stoppedBecause {
                Text("Stopped because: \(reason)").font(.caption).foregroundStyle(.orange)
            }
            
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    // The grey track is the whole turn; the coloured bar is this step's share of it
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * bar.width)
                        .offset(x: proxy.size.width * bar.start)
                }
            }
            .frame(height: 8)
        }
    }
}
