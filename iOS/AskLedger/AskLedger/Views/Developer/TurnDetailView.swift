import SwiftUI

// One turn: how it ended, how long it took in total, and the timeline of its steps
struct TurnDetailView: View {
    @State private var viewModel: TurnDetailViewModel
    
    init(viewModel: TurnDetailViewModel) {
        _viewModel = State(initialValue: viewModel)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let turn = viewModel.detail?.turn {
                    HStack {
                        OutcomeBadge(outcome: turn.outcome)
                        Spacer()
                        Text("Total \(DurationText.shortText(milliseconds: turn.totalMilliseconds))")
                            .font(.subheadline)
                    }
                    Text("Route: \(turn.route)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // An estimate: our own model is free, so this is what the same tokens would cost on Claude Haiku 5.5
                    Text("Estimated cost \(CostText.shortText(dollars: turn.estimatedCostDollars)) at Claude Haiku 5.5 prices")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Customer asked").font(.caption).foregroundStyle(.secondary)
                        Text(turn.question ?? "Not recorded")
                        Text("Assistant answered").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                        Text(viewModel.detail?.answer ?? "Not recorded")
                    }
                    .textSelection(.enabled)
                    
                    TurnTimelineView(bars: viewModel.bars, firstWordPosition: viewModel.firstWordPosition)
                    
                    if viewModel.firstWordPosition != nil {
                        Label("First word the customer saw", systemImage: "line.diagonal")
                            .font(.caption)
                            .foregroundStyle(.purple)
                    }
                    
                }
                
                if !viewModel.parts.isEmpty {
                    PartsList(parts: viewModel.parts)
                }
                
                if viewModel.state.isInProgress {
                    ProgressView()
                }
                if case .failed(let message) = viewModel.state {
                    ErrorMessageText(message: message)
                }
            }
            .padding()
        }
        .navigationTitle("Turn")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.loadTurn()
        }
    }
}

// A message with several requests: each part with its route and the lookups that ran for it
struct PartsList: View {
    let parts: [TurnPart]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Parts of this message").font(.caption).foregroundStyle(.secondary)
            ForEach(parts) { part in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Part \(part.position + 1) . \(part.route.isEmpty ? "no route" : part.route)")
                        .font(.subheadline.weight(.medium))
                    if part.answeredByFixedSentence {
                        Text("Answered with a fixed sentence, No model call").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(part.steps) { step in
                        Text(stepSummary(step)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // "Answer . 2.1 s" for most steps; a model call also shows what it would cost
    private func stepSummary(_ step: TurnStep) -> String {
        let timing = "\(step.title) . \(DurationText.shortText(milliseconds: step.durationMilliseconds))"
        guard let cost = step.estimatedCostDollars else { return timing }
        return "\(timing) . \(CostText.shortText(dollars: cost))"
    }
}
