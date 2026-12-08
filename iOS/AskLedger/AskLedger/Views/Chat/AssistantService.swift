import Foundation

protocol AssistantService {
    func streamAnswer(for question: String, sessionId: String, accessToken: String) -> AsyncThrowingStream<AnswerUpdate, Error>
    
    func history(sessionId: String, accessToken: String) async throws -> [ChatMessage]
}

struct LedgerAssistantService: AssistantService {
    let baseURL: URL
    let client: ServerClient
    
    private struct StoredMessage: Decodable {
        let messageId: String
        let role: String
        let text: String
        enum CodingKeys: String, CodingKey {
            case messageId = "message_id"
            case role, text
        }
    }
    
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
    
    func history(sessionId: String, accessToken: String) async throws -> [ChatMessage] {
        let request = URLRequest.authorizedGet(to: baseURL.appending(path: "sessions/\(sessionId)"), bearerToken: accessToken)
        
        do {
            let stored = try await client.send(request).decoded(as: [StoredMessage].self)
            return stored.map { ChatMessage(sender: $0.role == "user" ? .customer : .assistant, text: $0.text) }
        } catch ServerError.unexpectedStatus(404) {
            return []
        }
    }
}
