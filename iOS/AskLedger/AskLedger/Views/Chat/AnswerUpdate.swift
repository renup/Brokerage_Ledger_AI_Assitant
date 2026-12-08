import Foundation

enum AnswerUpdate: Equatable {
    case lookupStarted
    case words(String)
    case sources([String])
    case failed(message: String)
     
    private struct WordsPayload: Decodable { let text: String }
    private struct SourcesPayload: Decodable { let articles: [String] }
    private struct FailurePayload: Decodable { let message: String }
    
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
        case "sources":
            guard let payload = try? json.decoded(as: SourcesPayload.self) else { return nil }
            self = .sources(payload.articles)
        default:
            return nil
        }
    }
}
