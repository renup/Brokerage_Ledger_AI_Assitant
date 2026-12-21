import Foundation

// Reads the customer's accounts from the ledger. A protocol so the view model can be tested with a fake.
protocol AccountService {
    // This customer's own accounts (GET /me/accounts)
    func listMyAccounts(accessToken: String) async throws -> [Account]
}

struct DefaultAccountService: AccountService {
    private let client: ServerClient
    private let baseURL: URL
    
    init(client: ServerClient, baseURL: URL) {
        self.client = client
        self.baseURL = baseURL
    }
    
    func listMyAccounts(accessToken: String) async throws -> [Account] {
        let request = URLRequest.authorizedGet(to: baseURL.appending(path: "me/accounts"), bearerToken: accessToken)
        return try await client.send(request).decoded(as: [Account].self)
    }
}
