import Foundation
import Testing
@testable import AskLedger

// Tests the Home screen's view model against fake services.
@MainActor
struct HomeViewModelTests {

    // Answers with what the test sets
    private final class FakeAccountService: AccountService {
        var reply: Result<[Account], Error> = .success([])

        func listMyAccounts(accessToken: String) async throws -> [Account] { try reply.get() }
    }

    // Answers with what the test sets
    private final class FakeMoneyMovementService: MoneyMovementService {
        var withdrawalsReply: Result<[Withdrawal], Error> = .success([])
        var transfersReply: Result<[Transfer], Error> = .success([])

        func listPendingWithdrawals(accessToken: String) async throws -> [Withdrawal] { try withdrawalsReply.get() }
        func listUnfinishedTransfers(accessToken: String) async throws -> [Transfer] { try transfersReply.get() }
    }

    private final class ExpiryCounter { var count = 0 }

    private func account(_ id: Int, type: String = "Roth IRA") throws -> Account {
        let json = """
        {"id": \(id), "type": "\(type)", "number_last4": "4821", "cash_balance": 3250.75, "status": "active"}
        """
        return try Data(json.utf8).decoded(as: Account.self)
    }

    @Test func loadedAccountsAreShown() async throws {
        let service = FakeAccountService()
        service.reply = .success([try account(1), try account(2, type: "Individual")])
        let model = HomeViewModel(accountService: service, moneyMovementService: FakeMoneyMovementService(), accessToken: "t", onLoginExpired: {})
        await model.loadHome()
        #expect(model.accounts.map(\.id) == [1, 2])
        #expect(model.state == .succeeded)
    }

    @Test func aCustomerWithNoAccountsIsStillASuccess() async {
        let model = HomeViewModel(accountService: FakeAccountService(), moneyMovementService: FakeMoneyMovementService(), accessToken: "t", onLoginExpired: {})
        await model.loadHome()
        #expect(model.accounts.isEmpty)
        #expect(model.state == .succeeded)
    }

    @Test func aFailedReloadKeepsTheAccountsAlreadyShown() async throws {
        let service = FakeAccountService()
        service.reply = .success([try account(1)])
        let model = HomeViewModel(accountService: service, moneyMovementService: FakeMoneyMovementService(), accessToken: "t", onLoginExpired: {})
        await model.loadHome()
        service.reply = .failure(ServerError.notReachable)
        await model.loadHome()
        #expect(model.accounts.map(\.id) == [1])
        #expect(model.state == .failed(message: "Could not reach the ledger. Is it running on port 8000?"))
    }

    @Test func anExpiredLoginSendsTheCustomerToLoginWithoutAnError() async {
        let service = FakeAccountService()
        service.reply = .failure(ServerError.unauthorized)
        let expiry = ExpiryCounter()
        let model = HomeViewModel(accountService: service, moneyMovementService: FakeMoneyMovementService(), accessToken: "t", onLoginExpired: { expiry.count += 1 })
        await model.loadHome()
        #expect(expiry.count == 1)
        #expect(model.state == .idle)
    }

    @Test func anyOtherFailureShowsAGeneralMessage() async {
        let service = FakeAccountService()
        service.reply = .failure(ServerError.unreadableReply)
        let model = HomeViewModel(accountService: service, moneyMovementService: FakeMoneyMovementService(), accessToken: "t", onLoginExpired: {})
        await model.loadHome()
        #expect(model.state == .failed(message: "Could not load your accounts and activity"))
    }

    private func withdrawal(_ id: Int) throws -> Withdrawal {
        let json = """
        {"id": \(id), "amount": 1200.5, "bank": "Chase", "status": "pending", "business_day": 2, "total_days": 3}
        """
        return try Data(json.utf8).decoded(as: Withdrawal.self)
    }

    private func transfer(_ id: Int, status: String) throws -> Transfer {
        let json = """
        {"id": \(id), "direction": "in", "other_broker": "Fidelity", "account_type": "roth_ira", "status": "\(status)", "error_code": null}
        """
        return try Data(json.utf8).decoded(as: Transfer.self)
    }

    @Test func pendingWithdrawalsAndUnfinishedTransfersAreShownWithTheAccounts() async throws {
        let money = FakeMoneyMovementService()
        money.withdrawalsReply = .success([try withdrawal(7)])
        money.transfersReply = .success([try transfer(1, status: "failed"), try transfer(3, status: "in_progress")])
        let model = HomeViewModel(accountService: FakeAccountService(), moneyMovementService: money, accessToken: "t", onLoginExpired: {})
        await model.loadHome()
        #expect(model.pendingWithdrawals.map(\.id) == [7])
        #expect(model.unfinishedTransfers.map(\.id) == [1, 3])
        #expect(model.state == .succeeded)
    }

    // One failed lookup fails the load, but nothing already on screen is thrown away
    @Test func aFailedTransfersLookupKeepsEverythingAlreadyShown() async throws {
        let accounts = FakeAccountService()
        accounts.reply = .success([try account(1)])
        let money = FakeMoneyMovementService()
        money.withdrawalsReply = .success([try withdrawal(7)])
        let model = HomeViewModel(accountService: accounts, moneyMovementService: money, accessToken: "t", onLoginExpired: {})
        await model.loadHome()
        money.transfersReply = .failure(ServerError.notReachable)
        await model.loadHome()
        #expect(model.accounts.map(\.id) == [1])
        #expect(model.pendingWithdrawals.map(\.id) == [7])
        #expect(model.state == .failed(message: "Could not reach the ledger. Is it running on port 8000?"))
    }
}
