import Foundation
import Observation

// The Home screen: the customer's accounts with their balances, and what is still in progress:
// withdrawals waiting to be paid out and transfers that have not finished (failed ones too).
@Observable
@MainActor
final class HomeViewModel {
    private(set) var accounts: [Account] = []
    private(set) var state: RequestState = .idle
    private(set) var pendingWithdrawals: [Withdrawal] = []
    private(set) var unfinishedTransfers: [Transfer] = []
    
    private let accountService: AccountService
    private let moneyMovementService: MoneyMovementService
    private let accessToken: String
    private let onLoginExpired: () -> Void
    
    init(accountService: AccountService, moneyMovementService: MoneyMovementService, accessToken: String, onLoginExpired: @escaping () -> Void) {
        self.accountService = accountService
        self.moneyMovementService = moneyMovementService
        self.accessToken = accessToken
        self.onLoginExpired = onLoginExpired
    }
    
    // Loads everything on the screen (also used for pull to refresh). A failed reload keeps what is already on screen
    // and only shows the message, so a bad connection never empties the screen.
    func loadHome() async {
        state = .inProgress
        
        do {
            async let loadedAccounts = accountService.listMyAccounts(accessToken: accessToken)
            async let loadedWithdrawals = moneyMovementService.listPendingWithdrawals(accessToken: accessToken)
            async let loadedTransfers = moneyMovementService.listUnfinishedTransfers(accessToken: accessToken)
            (accounts, pendingWithdrawals, unfinishedTransfers) = try await (loadedAccounts, loadedWithdrawals, loadedTransfers)
            state = .succeeded
        } catch ServerError.notReachable {
            state = .failed(message: "Could not reach the ledger. Is it running on port 8000?")
        } catch ServerError.unauthorized {
            // Not a result to show: the screen is sent back to login
            state = .idle
            onLoginExpired()
        } catch {
            state = .failed(message: "Could not load your accounts and activity")
        }
    }
}
