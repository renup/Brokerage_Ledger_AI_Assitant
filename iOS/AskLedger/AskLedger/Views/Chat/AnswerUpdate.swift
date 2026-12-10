import Foundation

enum AnswerUpdate: Equatable {
    case lookupStarted
    case words(String)
    case sources([String])
    case failed(message: String)
    // The server has saved the whole answer and tells us its id (needed for the thumbs)
    case finished(messageId: String)
    // The assistant proposed a change (e.g. "Resend transfer #7"); nothing has happened yet
    case approvalRequested(Proposal)
     
    private struct WordsPayload: Decodable { let text: String }
    private struct SourcesPayload: Decodable { let articles: [String] }
    private struct FailurePayload: Decodable { let message: String }
    private struct FinishedPayload: Decodable {
        let messageId: String
        enum CodingKeys: String, CodingKey { case messageId = "message_id" }
    }
    
    init?(eventName: String, json: Data) {
        switch eventName {
        case "tool":
            self = .lookupStarted
        case "token":
            guard let payload = try? json.decoded(as: WordsPayload.self) else { return nil }
            self = .words(payload.text)
        case "error":
            let payload = try? json.decoded(as: FailurePayload.self)
            self = .failed(message: payload?.message ?? "Something went wrong")
        // "done" is the server's last event of an answer; it carries the id of the saved reply
        case "done":
            guard let payload = try? json.decoded(as: FinishedPayload.self) else { return nil }
            self = .finished(messageId: payload.messageId)
        case "sources":
            guard let payload = try? json.decoded(as: SourcesPayload.self) else { return nil }
            self = .sources(payload.articles)
        // One event per proposal; its JSON is the same shape the proposals list uses
        case "approval_required":
            guard let proposal = try? json.decoded(as: Proposal.self) else { return nil }
            self = .approvalRequested(proposal)
        default:
            return nil
        }
    }
}
