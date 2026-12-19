import Foundation
import Testing
@testable import AskLedger

// Tests the two Developer mode view models against a fake TracesService.
@MainActor
struct DeveloperViewModelTests {
    
    // Answers with what the test sets, and counts the calls
    private final class FakeTracesService: TracesService {
        var turnsReply: Result<[RecentTurn], Error> = .success([])
        var detailReply: Result<TurnDetail, Error> = .failure(ServerError.notReachable)
        
        func listRecentTurns(accessToken: String) async throws -> [RecentTurn] { try turnsReply.get() }
        func loadTurn(traceId: String, accessToken: String) async throws -> TurnDetail { try detailReply.get() }
    }
    
    private func turn(_ traceId: String, total: Int = 9000) throws -> RecentTurn {
        let json = """
        {"trace_id": "\(traceId)", "session_id": "s1", "route": "account", "outcome": "answered",
         "total_ms": \(total), "created_at": "2026-12-11T19:28:41.734736Z"}
        """
        return try Data(json.utf8).decoded(as: RecentTurn.self)
    }
    
    private func detail() throws -> TurnDetail {
        let json = """
        {"trace_id": "t1", "session_id": "s1", "route": "account", "outcome": "answered",
         "total_ms": 10000, "created_at": "2026-12-11T19:28:41.734736Z",
         "steps": [{"name": "route", "started_at_ms": 0, "duration_ms": 1000, "attributes": {}},
                   {"name": "first_word", "started_at_ms": 0, "duration_ms": 5000, "attributes": {}}]}
        """
        return try Data(json.utf8).decoded(as: TurnDetail.self)
    }
    
    private final class ExpiryCounter { var count = 0 }
    
    // ---- the list ----
    
    @Test func loadedTurnsAreShown() async throws {
        let service = FakeTracesService()
        service.turnsReply = .success([try turn("a"), try turn("b")])
        let model = RecentTurnsViewModel(tracesService: service, accessToken: "t", onLoginExpired: {})
        await model.loadRecentTurns()
        #expect(model.turns.map(\.traceId) == ["a", "b"])
        #expect(model.state == .succeeded)
    }
    
    @Test func anEmptyListIsStillASuccess() async {
        let model = RecentTurnsViewModel(tracesService: FakeTracesService(), accessToken: "t", onLoginExpired: {})
        await model.loadRecentTurns()
        #expect(model.turns.isEmpty)
        #expect(model.state == .succeeded)
    }
    
    @Test func aFailedReloadKeepsTheTurnsAlreadyShown() async throws {
        let service = FakeTracesService()
        service.turnsReply = .success([try turn("a")])
        let model = RecentTurnsViewModel(tracesService: service, accessToken: "t", onLoginExpired: {})
        await model.loadRecentTurns()
        service.turnsReply = .failure(ServerError.notReachable)
        await model.loadRecentTurns()
        #expect(model.turns.map(\.traceId) == ["a"])
        #expect(model.state == .failed(message: "Could not reach the assistant. Is it running on port 8001?"))
    }
    
    @Test func anExpiredLoginSendsTheCustomerToLoginWithoutAnError() async {
        let service = FakeTracesService()
        service.turnsReply = .failure(ServerError.unauthorized)
        let expiry = ExpiryCounter()
        let model = RecentTurnsViewModel(tracesService: service, accessToken: "t", onLoginExpired: { expiry.count += 1 })
        await model.loadRecentTurns()
        #expect(expiry.count == 1)
        #expect(model.state == .idle)
    }
    
    @Test func anyOtherFailureShowsAGeneralMessage() async {
        let service = FakeTracesService()
        service.turnsReply = .failure(ServerError.unreadableReply)
        let model = RecentTurnsViewModel(tracesService: service, accessToken: "t", onLoginExpired: {})
        await model.loadRecentTurns()
        #expect(model.state == .failed(message: "Could not load the recent turns"))
    }
    
    // ---- one turn ----
    
    @Test func beforeLoadingThereIsNothingToDraw() {
        let model = TurnDetailViewModel(traceId: "t1", tracesService: FakeTracesService(), accessToken: "t", onLoginExpired: {})
        #expect(model.detail == nil)
        #expect(model.bars.isEmpty)
        #expect(model.firstWordPosition == nil)
    }
    
    @Test func aLoadedTurnGivesBarsAndAFirstWordMarker() async throws {
        let service = FakeTracesService()
        service.detailReply = .success(try detail())
        let model = TurnDetailViewModel(traceId: "t1", tracesService: service, accessToken: "t", onLoginExpired: {})
        await model.loadTurn()
        #expect(model.state == .succeeded)
        #expect(model.bars.map(\.step.name) == ["route"])
        #expect(model.bars[0].width == 0.1)
        #expect(model.firstWordPosition == 0.5)
    }
    
    // ---- the customer's words ----

    @Test func theQuestionAndTheAnswerAreReadFromTheServer() throws {
        let json = """
        {"trace_id": "t1", "session_id": "s1", "route": "account", "outcome": "answered",
         "total_ms": 10000, "created_at": "2026-12-11T19:28:41.734736Z",
         "question": "Where is my withdrawal?", "answer": "It arrives tomorrow.", "steps": []}
        """
        let loaded = try Data(json.utf8).decoded(as: TurnDetail.self)
        #expect(loaded.turn.question == "Where is my withdrawal?")
        #expect(loaded.answer == "It arrives tomorrow.")
    }

    // Older servers, and turns whose messages are gone, send no words: the turn still loads
    @Test func aTurnWithNoWordsStillLoads() throws {
        let loaded = try detail()
        #expect(loaded.turn.question == nil)
        #expect(loaded.answer == nil)
    }

    @Test func aListedTurnCarriesItsQuestion() throws {
        let json = """
        {"trace_id": "a", "session_id": "s1", "route": "help", "outcome": "answered",
         "total_ms": 900, "created_at": "2026-12-11T19:28:41.734736Z", "question": "What is a 1099-B?"}
        """
        #expect(try Data(json.utf8).decoded(as: RecentTurn.self).question == "What is a 1099-B?")
    }

    // ---- the parts of a message ----
    
    // A turn whose steps are the given JSON objects
    private func detail(steps: String) throws -> TurnDetail {
        let json = """
        {"trace_id": "t1", "session_id": "s1", "route": "account,decline", "outcome": "answered",
         "total_ms": 10000, "created_at": "2026-12-11T19:28:41.734736Z", "steps": [\(steps)]}
        """
        return try Data(json.utf8).decoded(as: TurnDetail.self)
    }
    
    private let twoPartSteps = """
        {"name": "route", "started_at_ms": 0, "duration_ms": 500, "attributes": {}},
        {"name": "part", "started_at_ms": 600, "duration_ms": 0, "attributes": {"position": 0, "route": "account", "fixed_reply": false}},
        {"name": "tool:get_accounts", "started_at_ms": 600, "duration_ms": 40, "attributes": {"error": false}},
        {"name": "part", "started_at_ms": 5000, "duration_ms": 0, "attributes": {"position": 1, "route": "decline", "fixed_reply": true}}
        """
    
    @Test func eachPartMarkerStartsAPartWithItsOwnLookups() throws {
        let parts = TurnParts.parts(in: try detail(steps: twoPartSteps).steps)
        #expect(parts.map(\.route) == ["account", "decline"])
        #expect(parts.map(\.answeredByFixedSentence) == [false, true])
        // The lookup on the same millisecond as its marker still belongs to that part
        #expect(parts[0].steps.map(\.name) == ["tool:get_accounts"])
        #expect(parts[1].steps.isEmpty)
    }
    
    @Test func aMessageWithSeveralPartsShowsThemOnTheTurnScreen() async throws {
        let service = FakeTracesService()
        service.detailReply = .success(try detail(steps: twoPartSteps))
        let model = TurnDetailViewModel(traceId: "t1", tracesService: service, accessToken: "t", onLoginExpired: {})
        await model.loadTurn()
        #expect(model.parts.count == 2)
    }
    
    @Test func aMessageWithOnePartNeedsNoBreakdown() async throws {
        let oneMarker = """
        {"name": "part", "started_at_ms": 600, "duration_ms": 0, "attributes": {"position": 0, "route": "account", "fixed_reply": false}},
        {"name": "tool:get_accounts", "started_at_ms": 600, "duration_ms": 40, "attributes": {"error": false}}
        """
        let service = FakeTracesService()
        service.detailReply = .success(try detail(steps: oneMarker))
        let model = TurnDetailViewModel(traceId: "t1", tracesService: service, accessToken: "t", onLoginExpired: {})
        await model.loadTurn()
        #expect(model.parts.isEmpty)
    }
    
    // A marker has no length, so it must not be drawn as a bar in the timeline
    @Test func aPartMarkerIsNotATimelineBar() throws {
        let bars = TimelineLayout.bars(for: try detail(steps: twoPartSteps).steps, totalMilliseconds: 10000)
        #expect(bars.map(\.step.name) == ["route", "tool:get_accounts"])
    }
    
    @Test func aTurnThatCannotBeLoadedShowsAMessage() async {
        let model = TurnDetailViewModel(traceId: "t1", tracesService: FakeTracesService(), accessToken: "t", onLoginExpired: {})
        await model.loadTurn()
        #expect(model.detail == nil)
        #expect(model.state == .failed(message: "Could not reach assistant. Is it running on port 8001?"))
    }
    
    @Test func anExpiredLoginWhileOpeningATurnSendsTheCustomerToLogin() async {
        let service = FakeTracesService()
        service.detailReply = .failure(ServerError.unauthorized)
        let expiry = ExpiryCounter()
        let model = TurnDetailViewModel(traceId: "t1", tracesService: service, accessToken: "t", onLoginExpired: { expiry.count += 1 })
        await model.loadTurn()
        #expect(expiry.count == 1)
        #expect(model.state == .idle)
    }
}
