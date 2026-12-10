import Foundation
import Testing
@testable import AskLedger

// AnswerUpdate turns one server event (its name plus its JSON) into something the chat screen can act on.
@MainActor
struct AnswerUpdateTests {

    private func json(_ text: String) -> Data { Data(text.utf8) }

    @Test func toolEventMeansALookupStarted() {
        #expect(AnswerUpdate(eventName: "tool", json: json("{}")) == .lookupStarted)
    }

    @Test func tokenEventCarriesTheWords() {
        #expect(AnswerUpdate(eventName: "token", json: json(#"{"text":"Hello "}"#)) == .words("Hello "))
    }

    @Test func sourcesEventCarriesTheArticleTitles() {
        let update = AnswerUpdate(eventName: "sources", json: json(#"{"articles":["Withdrawals","Fees"]}"#))
        #expect(update == .sources(["Withdrawals", "Fees"]))
    }

    @Test func errorEventCarriesTheMessage() {
        #expect(AnswerUpdate(eventName: "error", json: json(#"{"message":"Busy"}"#)) == .failed(message: "Busy"))
    }

    // "done" is the server's last event of an answer; its message_id is what the thumbs need
    @Test func doneEventCarriesTheMessageId() {
        let update = AnswerUpdate(eventName: "done", json: json(#"{"message_id":"m9","trace_id":"t1"}"#))
        #expect(update == .finished(messageId: "m9"))
    }

    // The server sends one approval_required event per proposal, in the same shape as the proposals list
    @Test func approvalRequiredEventCarriesTheProposal() throws {
        let update = AnswerUpdate(eventName: "approval_required", json: json(#"{"action_id":"a1","kind":"retry_transfer","summary":"Resend transfer #7","status":"proposed","result":null}"#))
        guard case .approvalRequested(let proposal) = update else {
            Issue.record("Expected an approvalRequested update, got \(String(describing: update))")
            return
        }
        #expect(proposal.actionId == "a1")
        #expect(proposal.summary == "Resend transfer #7")
        #expect(proposal.status == .proposed)
    }

    // An error with unreadable JSON must still show the customer something, so it falls back to a default message.
    @Test func errorEventWithBrokenJsonUsesTheDefaultMessage() {
        #expect(AnswerUpdate(eventName: "error", json: json("oops")) == .failed(message: "Something went wrong"))
    }

    // Words or sources we cannot read are skipped (nil), not shown half-formed.
    @Test(arguments: ["token", "sources", "done", "approval_required"])
    func brokenJsonOnWordsOrSourcesIsIgnored(eventName: String) {
        #expect(AnswerUpdate(eventName: eventName, json: json("oops")) == nil)
    }

    @Test(arguments: ["", "surprise"])
    func eventsTheScreenDoesNotShowAreIgnored(eventName: String) {
        #expect(AnswerUpdate(eventName: eventName, json: json("{}")) == nil)
    }
}
