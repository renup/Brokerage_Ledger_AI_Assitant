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

    // An error with unreadable JSON must still show the customer something, so it falls back to a default message.
    @Test func errorEventWithBrokenJsonUsesTheDefaultMessage() {
        #expect(AnswerUpdate(eventName: "error", json: json("oops")) == .failed(message: "Something went wrong"))
    }

    // Words or sources we cannot read are skipped (nil), not shown half-formed.
    @Test(arguments: ["token", "sources"])
    func brokenJsonOnWordsOrSourcesIsIgnored(eventName: String) {
        #expect(AnswerUpdate(eventName: eventName, json: json("oops")) == nil)
    }

    @Test(arguments: ["done", "", "surprise"])
    func eventsTheScreenDoesNotShowAreIgnored(eventName: String) {
        #expect(AnswerUpdate(eventName: eventName, json: json("{}")) == nil)
    }
}
