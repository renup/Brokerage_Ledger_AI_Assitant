import SwiftUI

// The Developer mode list: recent turns, newest first. Tapping one opens its timeline.
struct RecentTurnsView: View {
    @State private var viewModel: RecentTurnsViewModel
    
    // Builds the screen model for one turn, so this view never needs the service or the token
    private let makeDetailModel: (String) -> TurnDetailViewModel
    
    init(viewModel: RecentTurnsViewModel, makeDetailModel: @escaping (String) -> TurnDetailViewModel) {
        _viewModel = State(initialValue: viewModel)
        self.makeDetailModel = makeDetailModel
    }
    var body: some View {
        List {
            ForEach(viewModel.turns) { turn in
                NavigationLink {
                    TurnDetailView(viewModel: makeDetailModel(turn.traceId))
                } label: {
                    TurnRow(turn: turn)
                }
            }
            if case .failed(let message) = viewModel.state {
                ErrorMessageText(message: message)
            }
        }
        .overlay {
            if viewModel.turns.isEmpty && viewModel.state == .succeeded {
                ContentUnavailableView("No turns yet", systemImage:"waveform.path", description: Text("Ask the assistant something first."))
            }
        }
        .navigationTitle("How it answered")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.loadRecentTurns()
        }
        .refreshable {
            await viewModel.loadRecentTurns()
        }
    }
}

private struct TurnRow: View {
    let turn: RecentTurn
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(turn.question ?? "Question not recorded")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(turn.route)
                    .font(.caption)
                
                Text(turn.startedAt.formatted(date: .omitted, time: .standard))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                OutcomeBadge(outcome: turn.outcome)
                Text(DurationText.shortText(milliseconds: turn.totalMilliseconds))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(CostText.shortText(dollars: turn.estimatedCostDollars))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
