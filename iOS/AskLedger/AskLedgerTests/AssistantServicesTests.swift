import Foundation
import Testing
@testable import AskLedger

// Tests LedgerAssistantService.history against a fake network (FakeServerClient): what request it sends,
// and how it turns the server's reply or error into messages.
struct AssistantServicesTests {
    
    private let baseURL = URL(string: "https://assistant.test")!
    
    // Builds the real service on top of the fake network; the client is returned too so a test can read what was sent
    private func makeService(reply: Result<Data, Error>) -> (service: LedgerAssistantService, client: FakeServerClient) {
        let client = FakeServerClient(reply: reply)
        return (LedgerAssistantService(baseURL: baseURL, client: client), client)
    }
    
    // A reply in the shape the server sends for GET /sessions/{id}: one customer message, one assistant answer
    private let twoStoredMessages = Data("""
        [
          {"message_id": "m1", "role": "user", "text": "hi", "sources": [], "ts": "2026-12-08T10:00:00Z"},
          {"message_id": "m2", "role": "assistant", "text": "Hello!", "sources": [], "ts": "2026-12-08T10:00:02Z"}
        ]
        """.utf8)

    // #require unwraps the optional first request, and stops the test (a failure) if nothing was sent,
    // so the lines below never run on a missing request
    @Test func historyAsksForTheSessionWithTheBearerToken() async throws {
        let (service, client) = makeService(reply: .success(twoStoredMessages))
        _ = try await service.history(sessionId: "abc", accessToken: "token")
        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "https://assistant.test/sessions/abc")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }
    
    @Test func historyTurnsStoredMessagesIntoChatMessages() async throws {
        let (service, _) = makeService(reply: .success(twoStoredMessages))
        let messages = try await service.history(sessionId: "abc", accessToken: "token")
        #expect(messages.count == 2)
        #expect(messages.map(\.text) == ["hi", "Hello!"])
        #expect(messages.map(\.sender) == [.customer, .assistant])
        #expect(messages.map(\.serverId) == ["m1", "m2"])
    }
    
    // The server says "not found" for a conversation with no messages yet. For the app that is an empty list, not an error:
    // so this test calls history normally (no "throws") and checks the list is empty.
    @Test func sessionNotFoundMeansAnEmptyHistory() async throws {
        let (service, _) = makeService(reply: .failure(ServerError.unexpectedStatus(404)))
        let messages = try await service.history(sessionId: "new", accessToken: "token")
        #expect(messages.isEmpty)
    }
    
    // Anything other than "not found" is a real problem and must reach the screen, not be turned into an empty list
    @Test func otherServerFailuresAreNotHidden() async {
        let (service, _) = makeService(reply: .failure(ServerError.unexpectedStatus(500)))
        await #expect(throws: ServerError.unexpectedStatus(500)) {
            try await service.history(sessionId: "abc", accessToken: "token")
        }
    }
    
    // The view model needs to hear "unauthorized" to send the customer back to login
    @Test func expiredLoginIsPassedOn() async {
        let (service, _) = makeService(reply: .failure(ServerError.unauthorized))
        await #expect(throws: ServerError.unauthorized) {
            try await service.history(sessionId: "abc", accessToken: "token")
        }
    }
    
    @Test func unreadableHistoryIsReportedAsUnreadable() async {
        let (service, _) = makeService(reply: .success(Data("not json".utf8)))
        await #expect(throws: ServerError.unreadableReply) {
            try await service.history(sessionId: "abc", accessToken: "token")
        }
    }
    
    // The server sends the saved thumb as "up" or "down", or null when the customer never rated that answer.
    // History must carry it onto each message so the thumb is still shown after the app is relaunched.
    @Test func historyKeepsTheSavedThumb() async throws {
        let storedWithThumbs = Data("""
            [
              {"message_id": "m1", "role": "assistant", "text": "Liked", "sources": [], "ts": "2026-12-08T10:00:00Z", "rating": "up"},
              {"message_id": "m2", "role": "assistant", "text": "Disliked", "sources": [], "ts": "2026-12-08T10:00:02Z", "rating": "down"},
              {"message_id": "m3", "role": "assistant", "text": "Never rated", "sources": [], "ts": "2026-12-08T10:00:04Z", "rating": null}
            ]
            """.utf8)
        let (service, _) = makeService(reply: .success(storedWithThumbs))
        let messages = try await service.history(sessionId: "abc", accessToken: "token")
        #expect(messages.map(\.rating) == [.up, .down, nil])
    }

}
