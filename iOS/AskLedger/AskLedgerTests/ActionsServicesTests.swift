//

import Testing
import Foundation
@testable import AskLedger

struct ActionsServicesTests {
    
    private let baseURL = URL(string: "https://assistant.test")!
    
    private func proposalReply(status: String, result: String = "null") -> Data {
        Data("""
            {"action_id": "a1", "kind": "retry_transfer", "summary": "Resend transfer #7", "status": "\(status)", "result": \(result)}
            """.utf8)
    }
    
    private func waitingProposal() throws -> Proposal {
        try proposalReply(status: "proposed").decoded(as: Proposal.self)
    }
    
    private func makeService(reply: Result<Data, Error>) -> (service: DefaultActionsService, client: FakeServerClient) {
        let client = FakeServerClient(reply: reply)
        return (DefaultActionsService(client: client, baseURL: baseURL), client)
    }

    @Test func waitingProposalsAreListedWithTheBearerToken() async throws {
        let list = Data("[".utf8) + proposalReply(status: "proposed") + Data("]".utf8)
        let (service, client) = makeService(reply: .success(list))
        let proposals = try await service.listWaitingProposals(accessToken: "token")
        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "https://assistant.test/actions")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(proposals.map(\.actionId) == ["a1"])
    }
    
    // POST /actions/a1/approve, no body; the returned proposal shows what happened
    @Test func approvingPostsToTheApproveUrlAndReturnsTheOutcome() async throws {
        let (service, client) = makeService(reply: .success(proposalReply(status: "executed")))
        let outcome = try await service.approveProposal(try waitingProposal(), accessToken: "token")
        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "https://assistant.test/actions/a1/approve")
        #expect(request.httpMethod == "POST")
        #expect(request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(outcome.status == .executed)
    }

    // The server answers 200 even when the change could not run, so a failure arrives as a normal reply
    @Test func approvingAChangeThatFailedReturnsTheReason() async throws {
        let failed = proposalReply(status: "failed", result: #"{"reason": "Transfer already completed"}"#)
        let (service, _) = makeService(reply: .success(failed))
        let outcome = try await service.approveProposal(try waitingProposal(), accessToken: "token")
        #expect(outcome.status == .failed)
        #expect(outcome.failureReason == "Transfer already completed")
    }

    @Test func rejectingPostsToTheRejectUrl() async throws {
        let (service, client) = makeService(reply: .success(proposalReply(status: "rejected")))
        let outcome = try await service.rejectProposal(try waitingProposal(), accessToken: "token")
        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "https://assistant.test/actions/a1/reject")
        #expect(request.httpMethod == "POST")
        #expect(outcome.status == .rejected)
    }

    // A server error must reach the view model, not be swallowed
    @Test func serverFailuresAreNotHidden() async throws {
        let (service, _) = makeService(reply: .failure(ServerError.unauthorized))
        let proposal = try waitingProposal()
        await #expect(throws: ServerError.unauthorized) {
            try await service.approveProposal(proposal, accessToken: "token")
        }
    }
}
