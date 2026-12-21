import SwiftUI

// The Home screen: the customer's accounts and what is still in progress. Pull down to refresh.
struct HomeView: View {
    @State private var viewModel: HomeViewModel
    let askAboutFailure: (String) -> Void
    
    init(viewModel: HomeViewModel, askAboutFailure: @escaping (String) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.askAboutFailure = askAboutFailure
    }
    
    var body: some View {
        List {
            if case .failed(let error) = viewModel.state {
                ErrorMessageText(message: error)
            }
            Section("Accounts") {
                ForEach(viewModel.accounts) { account in
                    AccountRow(account: account)
                }
            }
            // Only when there is something to show
            if !viewModel.pendingWithdrawals.isEmpty || !viewModel.unfinishedTransfers.isEmpty {
                Section("In progress") {
                    ForEach(viewModel.pendingWithdrawals) { withdrawal in
                        WithdrawalRow(withdrawal: withdrawal)
                    }
                    
                    ForEach(viewModel.unfinishedTransfers) { transfer in
                        TransferRow(transfer: transfer, askAssistant: {
                            askAboutFailure(transfer.questionAboutFailure)
                        })
                    }
                }
            }
        }
        // A spinner only the first time, while there is nothing on screen yet
        .overlay {
            if viewModel.state == .inProgress && viewModel.accounts.isEmpty {
                ProgressView()
            }
        }
        .refreshable {
            await viewModel.loadHome()
        }
        .task {
            await viewModel.loadHome()
        }
    }
}
