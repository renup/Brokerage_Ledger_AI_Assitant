import Foundation

// Reads the withdrawals and transfers that have not finished. A protocol so the view model can be tested with a fake.
protocol MoneyMovementService {
    // Withdrawals still waiting to be paid out (GET /me/withdrawals?status=pending)
    func listPendingWithdrawals(accessToken: String) async throws -> [Withdrawal]

    // Transfers that are not completed, failed ones included (GET /me/transfers)
    func listUnfinishedTransfers(accessToken: String) async throws -> [Transfer]
}

struct DefaultMoneyMovementService: MoneyMovementService {
    
    let client: ServerClient
    let baseURL: URL
    
    init(client: ServerClient, baseURL: URL) {
        self.client = client
        self.baseURL = baseURL
    }
    
    func listPendingWithdrawals(accessToken: String) async throws -> [Withdrawal] {
        let address = baseURL.appending(path: "me/withdrawals").appending(queryItems: [URLQueryItem(name: "status", value: "pending")])
        let request = URLRequest.authorizedGet(to: address, bearerToken: accessToken)
        return try await client.send(request).decoded(as: [Withdrawal].self)
    }
    
    func listUnfinishedTransfers(accessToken: String) async throws -> [Transfer] {
        let address = baseURL.appending(path: "me/transfers")
        let request = URLRequest.authorizedGet(to: address, bearerToken: accessToken)
        let allTransfers = try await client.send(request).decoded(as: [Transfer].self)
        // The ledger cannot ask for "not completed", so the finished ones are dropped here
        return allTransfers.filter { $0.status != "completed" }
    }
}
