import Testing
import Foundation
@testable import AskLedger

// Tests DefaultFeedbackService against a fake network: the request it builds, and how it passes on a server error.
struct FeedbackServiceTests {
    
    private let baseURL = URL(string: "http://assistant.test")!

    @Test func ratingPostsTheMessageIdAndThumbToTheSession() async throws {
        let client = FakeServerClient()
        let service = DefaultFeedbackService(client: client, baseURL: baseURL)
        
        try await service.rate(messageId: "m2", as: .down, sessionId: "abc", accessToken: "token")
        
        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "http://assistant.test/chat/abc/feedback")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        let body = try #require(request.httpBody)
        let sent = try JSONDecoder().decode([String: String].self, from: body)
        #expect(sent == ["message_id": "m2", "rating": "down"])
    }
    
    // The view model decides what to show for each error, so the service must not swallow or change it
    @Test func serverFailureIsPassedOn() async {
        let client = FakeServerClient(reply: .failure(ServerError.unexpectedStatus(404)))
        let service = DefaultFeedbackService(client: client, baseURL: baseURL)
        await #expect(throws: ServerError.unexpectedStatus(404)) {
            try await service.rate(messageId: "m2", as: .up, sessionId: "abc", accessToken: "token")
        }
    }

}
