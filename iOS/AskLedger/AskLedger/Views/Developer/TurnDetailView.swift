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
