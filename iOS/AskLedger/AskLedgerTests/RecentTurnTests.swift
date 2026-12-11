import Foundation
import Testing
@testable import AskLedger

// Tests how the server's /traces JSON becomes the Developer mode list, and how the list is requested.
struct RecentTurnTests {
    
    private let baseURL = URL(string: "https://assistant.test")!
    
    // A turn exactly as the server sends it (copied from a real reply), with only the parts a test cares about changed
    private func turnJSON(outcome: String = "answered", createdAt: String = "2026-12-11T19:28:41.734736Z") -> String {
        """
        {"trace_id": "ab2f4716-aaaa", "session_id": "s1", "route": "account,help,reference",
         "outcome": "\(outcome)", "total_ms": 9454, "created_at": "\(createdAt)"}
        """
    }
    
    // ---- the date ----
    
    @Test func theServersTimeWithMicrosecondsIsRead() throws {
        let date = try #require(ServerDate.parse("2026-12-11T19:28:41.734736Z"))
        let parts = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: date)
        #expect((parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) == (2026, 12, 11, 19, 28, 41))
    }
    
    @Test func textThatIsNotATimeGivesNothing() {
        #expect(ServerDate.parse("yesterday") == nil)
        #expect(ServerDate.parse("") == nil)
    }
    
    // ---- one turn ----
    
    @Test func aTurnKeepsWhatTheListShows() throws {
        let turn = try Data(turnJSON().utf8).decoded(as: RecentTurn.self)
        #expect(turn.traceId == "ab2f4716-aaaa")
        #expect(turn.id == turn.traceId)
        #expect(turn.route == "account,help,reference")
        #expect(turn.outcome == .answered)
        #expect(turn.totalMilliseconds == 9454)
    }
    
    @Test func eachKnownOutcomeIsRecognised() throws {
        let outcomes: [(String, TurnOutcome)] = [("answered", .answered), ("stopped_by_guard", .stoppedByGuard), ("error", .error)]
        for (written, expected) in outcomes {
            #expect(try Data(turnJSON(outcome: written).utf8).decoded(as: RecentTurn.self).outcome == expected)
        }
    }
    
    // A kind of ending the app has never heard of must not break the whole list
    @Test func anUnknownOutcomeBecomesOther() throws {
        let turn = try Data(turnJSON(outcome: "timed_out").utf8).decoded(as: RecentTurn.self)
        #expect(turn.outcome == .other)
    }
    
    @Test func aBadDateIsAnUnreadableReplyNotACrash() {
        #expect(throws: ServerError.unreadableReply) {
            try Data(turnJSON(createdAt: "yesterday").utf8).decoded(as: RecentTurn.self)
        }
    }
    
    // ---- the service ----
    
    @Test func recentTurnsAreRequestedWithTheBearerToken() async throws {
        let client = FakeServerClient(reply: .success(Data("[\(turnJSON()), \(turnJSON(outcome: "error"))]".utf8)))
        let turns = try await DefaultTracesService(client: client, baseURL: baseURL).listRecentTurns(accessToken: "token")
        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "https://assistant.test/traces")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(turns.map(\.outcome) == [.answered, .error])
    }
    
    @Test func anEmptyListIsNotAnError() async throws {
        let client = FakeServerClient(reply: .success(Data("[]".utf8)))
        #expect(try await DefaultTracesService(client: client, baseURL: baseURL).listRecentTurns(accessToken: "token").isEmpty)
    }
    
    @Test func anExpiredLoginSurfacesAsUnauthorized() async {
        let client = FakeServerClient(reply: .failure(ServerError.unauthorized))
        await #expect(throws: ServerError.unauthorized) {
            try await DefaultTracesService(client: client, baseURL: baseURL).listRecentTurns(accessToken: "stale")
        }
    }
}
