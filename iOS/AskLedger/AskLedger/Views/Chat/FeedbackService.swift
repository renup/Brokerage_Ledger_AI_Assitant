import Foundation

// The customer's thumb on one answer. The raw values are the exact words the server uses ("up" or "down"),
// both when we send a thumb and when it comes back in the conversation history (so Codable, not just Encodable).
enum AnswerRating: String, Codable {
    case up, down
}

// Sends the customer's thumb to the server. A protocol so the view model can be tested with a fake.
protocol FeedbackService {
    func rate(messageId: String, as rating: AnswerRating, sessionId: String, accessToken: String) async throws
}

// The real implementation: POST /chat/{session}/feedback on the assistant server
struct DefaultFeedbackService: FeedbackService {
    private let client: ServerClient
    private let baseURL: URL
    
    init(client: ServerClient, baseURL: URL) {
        self.client = client
        self.baseURL = baseURL
    }
    
    // The JSON the server expects: {"message_id": ..., "rating": "up" | "down"}
    private struct FeedbackBody: Encodable {
        let messageId: String
        let rating: AnswerRating
        enum CodingKeys: String, CodingKey {
            case messageId = "message_id"
            case rating
        }
    }
    
    // Throws ServerError (unauthorized, notReachable, ...) when the server does not take the rating
    func rate(messageId: String, as rating: AnswerRating, sessionId: String, accessToken: String) async throws {
        let request = try URLRequest.jsonPost(to: baseURL.appending(path: "chat/\(sessionId)/feedback"), body: FeedbackBody(messageId: messageId, rating: rating), bearerToken: accessToken)
        _ = try await client.send(request)
    }
}
