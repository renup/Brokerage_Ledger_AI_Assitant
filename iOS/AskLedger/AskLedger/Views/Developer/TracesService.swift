import Foundation

// Reads how the assistant answered recent messages. A protocol so the view model can be tested with a fake.
protocol TracesService {
    // This customer's recent turns, newest first (GET /traces)
    func listRecentTurns(accessToken: String) async throws -> [RecentTurn]

    // One turn with its steps (GET /traces/{trace_id})
    func loadTurn(traceId: String, accessToken: String) async throws -> TurnDetail
}

struct DefaultTracesService: TracesService {
    private let client: ServerClient
    private let baseURL: URL
    
    init(client: ServerClient, baseURL: URL) {
        self.client = client
        self.baseURL = baseURL
    }
    
    func listRecentTurns(accessToken: String) async throws -> [RecentTurn] {
        let request = URLRequest.authorizedGet(to: baseURL.appending(path: "traces"), bearerToken: accessToken)
        return try await client.send(request).decoded(as: [RecentTurn].self)
    }
    
    func loadTurn(traceId: String, accessToken: String) async throws -> TurnDetail {
        let request = URLRequest.authorizedGet(to: baseURL.appending(path: "traces/\(traceId)"), bearerToken: accessToken)
        return try await client.send(request).decoded(as: TurnDetail.self)
    }
}
