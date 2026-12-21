import Testing
import Foundation
@testable import AskLedger

// Tests Account decoding and DefaultAccountService against a fake network: the request it builds, and how it passes on an error.
struct AccountServiceTests {

    private let baseURL = URL(string: "http://ledger.test")!

    private let twoAccountsJSON = """
    [{"id": 1, "type": "Roth IRA", "number_last4": "4821", "cash_balance": 3250.75, "status": "active"},
     {"id": 2, "type": "Individual", "number_last4": "9930", "cash_balance": 0.1, "status": "restricted"}]
    """

    @Test func accountsAreReadWithTheirBalancesExactly() async throws {
        let client = FakeServerClient(reply: .success(Data(twoAccountsJSON.utf8)))
        let accounts = try await DefaultAccountService(client: client, baseURL: baseURL).listMyAccounts(accessToken: "token")

        #expect(accounts.map(\.type) == ["Roth IRA", "Individual"])
        #expect(accounts[0].numberLast4 == "4821")
        #expect(accounts[0].cashBalance == Decimal(string: "3250.75"))
        // 0.1 must stay 0.1: the reason money is a Decimal and not a Double
        #expect(accounts[1].cashBalance == Decimal(string: "0.1"))
    }

    @Test func accountsAreRequestedFromTheLedgerWithTheCustomersToken() async throws {
        let client = FakeServerClient(reply: .success(Data("[]".utf8)))
        _ = try await DefaultAccountService(client: client, baseURL: baseURL).listMyAccounts(accessToken: "token")

        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "http://ledger.test/me/accounts")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }

    // The view model decides what to show for each error, so the service must not swallow or change it
    @Test func serverFailureIsPassedOn() async {
        let client = FakeServerClient(reply: .failure(ServerError.unauthorized))
        await #expect(throws: ServerError.unauthorized) {
            try await DefaultAccountService(client: client, baseURL: baseURL).listMyAccounts(accessToken: "token")
        }
    }
}
