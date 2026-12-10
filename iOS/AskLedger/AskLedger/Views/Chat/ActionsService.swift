import Foundation

// Reads and decides the assistant's proposals. A protocol so the view model can be tested with a fake.
protocol ActionsService {
    // The proposals still waiting for the customer's decision (GET /actions)
    func listWaitingProposals(accessToken: String) async throws -> [Proposal]
    // Runs the change. Returns the proposal as it is afterwards: status .executed, or .failed with failureReason
    func approveProposal(_ proposal: Proposal, accessToken: String) async throws -> Proposal
    // Says no. Nothing is changed on the account.
    func rejectProposal(_ proposal: Proposal, accessToken: String) async throws -> Proposal
}

// The real implementation, talking to the assistant server
struct DefaultActionsService: ActionsService {
    private let client: ServerClient
    private let baseURL: URL
    
    init(client: ServerClient, baseURL: URL) {
        self.client = client
        self.baseURL = baseURL
    }
    
    // Approve and reject differ only by the last word of the URL: POST /actions/{id}/{verb}
    private func decide(_ proposal: Proposal, verb: String, accessToken: String) async throws -> Proposal {
        let request = URLRequest.authorizedPost(to: baseURL.appending(path: "actions/\(proposal.actionId)/\(verb)"), bearerToken: accessToken)
        return try await client.send(request).decoded(as: Proposal.self)
    }
    
    func listWaitingProposals(accessToken: String) async throws -> [Proposal] {
        let request = URLRequest.authorizedGet(to: baseURL.appending(path: "actions"), bearerToken: accessToken)
        return try await client.send(request).decoded(as: [Proposal].self)
    }
    
    // The server answers 200 even when ledger-core refused the change, so the caller must read status and failureReason
    func approveProposal(_ proposal: Proposal, accessToken: String) async throws -> Proposal {
        try await decide(proposal, verb: "approve", accessToken: accessToken)
    }
    
    func rejectProposal(_ proposal: Proposal, accessToken: String) async throws -> Proposal {
        try await decide(proposal, verb: "reject", accessToken: accessToken)
    }
}
