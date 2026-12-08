import Foundation

protocol AssistantService {
    func streamAnswer(for question: String, sessionId: String, accessToken: String) -> AsyncThrowingStream<AnswerUpdate, Error>
}

struct LedgerAssistantService: AssistantService {
    let baseURL: URL
    let client: ServerClient
    
    private struct ChatBody: Encodable {
        let message: String
        let sessionId: String
        enum CodingKeys: String, CodingKey {
            case sessionId = "session_id"
            case message
        }
        
    }
    
    func streamAnswer(for question: String, sessionId: String, accessToken: String) -> AsyncThrowingStream<AnswerUpdate, Error> {
        
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = try URLRequest.jsonPost(to: baseURL.appending(path: "chat"), body: ChatBody(message: question, sessionId: sessionId), bearerToken: accessToken)
                    request.timeoutInterval = 120
                    
                    var parser = ServerSentEventParser()
                    
                    for try await line in client.streamLines(request) {
                        if let sent = parser.feed(line: line), let update = AnswerUpdate(eventName: sent.name, json: sent.data) {
                            continuation.yield(update)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        
    }
}
