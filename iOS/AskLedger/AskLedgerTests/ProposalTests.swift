import Foundation
import Testing
@testable import AskLedger

// Tests how the server's proposal JSON becomes a Proposal (the status and the failure reason the card shows).
// Each reply has the extra fields the server really sends (kind, dates); the app must ignore them.
struct ProposalTests {
    
    // The server's reply, with only the parts a test cares about changed
    private func proposalJSON(status: String, result: String) -> Data {
        Data("""
            {"action_id": "a1", "kind": "retry_transfer", "summary": "Resend transfer #7", "status": "\(status)",
             "created_at": "2026-12-09T10:00:00.123456Z", "expires_at": "2026-12-10T10:00:00.123456Z",
             "decided_at": null, "result": \(result)}
            """.utf8)
    }
    
    @Test func waitingProposalHasNoFailureReason() throws {
        let proposal = try proposalJSON(status: "proposed", result: "null").decoded(as: Proposal.self)
        #expect(proposal.actionId == "a1")
        #expect(proposal.summary == "Resend transfer #7")
        #expect(proposal.status == .proposed)
        #expect(proposal.failureReason == nil)
    }
    
    // A failed change keeps the server's reason, so the card can tell the customer why it did not happen
    @Test func failedProposalKeepsItsReason() throws {
        let proposal = try proposalJSON(status: "failed", result: #"{"reason": "Transfer already completed"}"#).decoded(as: Proposal.self)
        #expect(proposal.status == .failed)
        #expect(proposal.failureReason == "Transfer already completed")
    }
    
    // ledger-core's answer after a successful change has no "reason": that must not be an error
    @Test func executedProposalWithAResultHasNoFailureReason() throws {
        let proposal = try proposalJSON(status: "executed", result: #"{"transfer_id": 7, "status": "retrying"}"#).decoded(as: Proposal.self)
        #expect(proposal.status == .executed)
        #expect(proposal.failureReason == nil)
    }
}
