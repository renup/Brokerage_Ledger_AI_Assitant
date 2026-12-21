import Testing
import Foundation
@testable import AskLedger

// Tests DefaultMoneyMovementService against a fake network: the requests it builds and what it keeps of the replies.
struct MoneyMovementServiceTests {

    private let baseURL = URL(string: "http://ledger.test")!

    // Shaped like the ledger's real replies: ids are numbers, and there are fields the app does not use
    private let withdrawalsJSON = """
    [{"id": 7, "amount": 1200.5, "bank": "Chase", "status": "pending", "created_at": "2026-12-10T12:00:00Z",
      "expected_by": "2026-12-13T12:00:00Z", "business_day": 2, "total_days": 3}]
    """

    private let transfersJSON = """
    [{"id": 1, "direction": "in", "other_broker": "Fidelity", "account_type": "roth_ira", "status": "failed",
      "error_code": "214", "created_at": "2026-12-01T12:00:00Z", "expected_by": "2026-12-08T12:00:00Z"},
     {"id": 2, "direction": "in", "other_broker": "Vanguard", "account_type": "individual", "status": "completed",
      "error_code": null, "created_at": "2026-11-01T12:00:00Z", "expected_by": "2026-11-08T12:00:00Z"},
     {"id": 3, "direction": "out", "other_broker": "Schwab", "account_type": "individual", "status": "in_progress",
      "error_code": null, "created_at": "2026-12-15T12:00:00Z", "expected_by": "2026-12-22T12:00:00Z"}]
    """

    @Test func pendingWithdrawalsAreReadAndAskedForByStatus() async throws {
        let client = FakeServerClient(reply: .success(Data(withdrawalsJSON.utf8)))
        let withdrawals = try await DefaultMoneyMovementService(client: client, baseURL: baseURL).listPendingWithdrawals(accessToken: "token")

        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "http://ledger.test/me/withdrawals?status=pending")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(withdrawals.map(\.id) == [7])
        #expect(withdrawals[0].amount == Decimal(string: "1200.5"))
        #expect(withdrawals[0].businessDay == 2)
        #expect(withdrawals[0].totalDays == 3)
    }

    @Test func completedTransfersAreDroppedAndFailedOnesKept() async throws {
        let client = FakeServerClient(reply: .success(Data(transfersJSON.utf8)))
        let transfers = try await DefaultMoneyMovementService(client: client, baseURL: baseURL).listUnfinishedTransfers(accessToken: "token")

        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "http://ledger.test/me/transfers")
        #expect(transfers.map(\.id) == [1, 3])
        #expect(transfers[0].errorCode == "214")
        #expect(transfers[1].errorCode == nil)
    }

    // The view model decides what to show for each error, so the service must not swallow or change it
    @Test func serverFailureIsPassedOn() async {
        let client = FakeServerClient(reply: .failure(ServerError.notReachable))
        let service = DefaultMoneyMovementService(client: client, baseURL: baseURL)
        await #expect(throws: ServerError.notReachable) {
            try await service.listPendingWithdrawals(accessToken: "token")
        }
        await #expect(throws: ServerError.notReachable) {
            try await service.listUnfinishedTransfers(accessToken: "token")
        }
    }
}
