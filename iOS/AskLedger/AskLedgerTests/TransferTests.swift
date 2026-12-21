import Testing
import Foundation
@testable import AskLedger

// Tests the question the Fix button types into the chat.
struct TransferTests {

    private func transfer(direction: String, errorCode: String?) throws -> Transfer {
        let code = errorCode.map { "\"\($0)\"" } ?? "null"
        let json = """
        {"id": 1, "direction": "\(direction)", "other_broker": "Fidelity", "account_type": "roth_ira", "status": "failed", "error_code": \(code)}
        """
        return try Data(json.utf8).decoded(as: Transfer.self)
    }

    @Test func theQuestionNamesTheBrokerAndTheErrorCode() throws {
        let question = try transfer(direction: "in", errorCode: "214").questionAboutFailure
        #expect(question == "My transfer from Fidelity failed with error 214. What went wrong and how do I fix it?")
    }

    @Test func aTransferWithoutAnErrorCodeLeavesTheCodeOut() throws {
        let question = try transfer(direction: "in", errorCode: nil).questionAboutFailure
        #expect(question == "My transfer from Fidelity failed. What went wrong and how do I fix it?")
    }

    @Test func anOutgoingTransferSaysTo() throws {
        let question = try transfer(direction: "out", errorCode: "214").questionAboutFailure
        #expect(question.hasPrefix("My transfer to Fidelity failed"))
    }
}
