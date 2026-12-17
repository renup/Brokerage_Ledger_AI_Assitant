import Foundation
import Testing
@testable import AskLedger

// Tests how one turn's steps are read from the server's JSON and how they are laid out as a timeline.
struct TimelineTests {
    
    private let baseURL = URL(string: "https://assistant.test")!
    
    // A step as the server sends it
    private func stepJSON(name: String, start: Int, duration: Int, attributes: String = "{}") -> String {
        """
        {"name": "\(name)", "started_at_ms": \(start), "duration_ms": \(duration), "attributes": \(attributes)}
        """
    }
    
    private func step(_ name: String, start: Int, duration: Int, attributes: String = "{}") throws -> TurnStep {
        try Data(stepJSON(name: name, start: start, duration: duration, attributes: attributes).utf8).decoded(as: TurnStep.self)
    }
    
    // ---- reading steps ----
    
    @Test func aStepKeepsItsNameAndTimes() throws {
        let step = try step("route", start: 0, duration: 300)
        #expect(step.name == "route")
        #expect(step.startedAtMilliseconds == 0)
        #expect(step.durationMilliseconds == 300)
        #expect(step.failed == false)
        #expect(step.stoppedBecause == nil)
    }
    
    @Test func aLookupThatReturnedAnErrorIsMarkedFailed() throws {
        #expect(try step("tool:get_accounts", start: 300, duration: 13, attributes: "{\"error\": true}").failed)
        #expect(try step("tool:get_accounts", start: 300, duration: 13, attributes: "{\"error\": false}").failed == false)
    }
    
    @Test func theGuardsReasonIsKept() throws {
        let step = try step("answer_guard", start: 9000, duration: 0, attributes: "{\"stopped_because\": \"unbacked_figure\"}")
        #expect(step.stoppedBecause == "unbacked_figure")
    }
    
    @Test func aStepWithNoAttributesStillReads() throws {
        let json = "{\"name\": \"route\", \"started_at_ms\": 0, \"duration_ms\": 5}"
        let step = try Data(json.utf8).decoded(as: TurnStep.self)
        #expect(step.failed == false)
    }
    
    @Test func stepsAreNamedForPeople() throws {
        #expect(try step("route", start: 0, duration: 1).title == "Router")
        #expect(try step("first_word", start: 0, duration: 1).title == "First Word")
        #expect(try step("answer_guard", start: 0, duration: 1).title == "Answer Guard")
        #expect(try step("tool:get_accounts", start: 0, duration: 1).title == "Lookup: get_accounts")
    }
    
    @Test func aNameWeDoNotKnowIsShownAsItIs() throws {
        #expect(try step("rerank", start: 0, duration: 1).title == "rerank")
    }
    
    @Test func twoLookupsOfTheSameToolHaveDifferentIds() throws {
        let first = try step("tool:get_accounts", start: 300, duration: 13)
        let second = try step("tool:get_accounts", start: 900, duration: 13)
        #expect(first.id != second.id)
    }
    
    // ---- reading a whole turn ----
    
    @Test func aTurnWithItsStepsIsRead() async throws {
        let json = """
        {"trace_id": "ab2f", "session_id": "s1", "route": "account", "outcome": "stopped_by_guard",
         "total_ms": 9454, "created_at": "2026-12-11T19:28:41.734736Z",
         "steps": [\(stepJSON(name: "route", start: 0, duration: 300)),
                   \(stepJSON(name: "answer_guard", start: 9400, duration: 0, attributes: "{\"stopped_because\": \"links\"}"))]}
        """
        let client = FakeServerClient(reply: .success(Data(json.utf8)))
        let detail = try await DefaultTracesService(client: client, baseURL: baseURL).loadTurn(traceId: "ab2f", accessToken: "token")
        #expect(detail.turn.traceId == "ab2f")
        #expect(detail.turn.outcome == .stoppedByGuard)
        #expect(detail.steps.map(\.name) == ["route", "answer_guard"])
        let request = try #require(client.sentRequests.first)
        #expect(request.url?.absoluteString == "https://assistant.test/traces/ab2f")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }
    
    @Test func aTurnThatIsNotFoundIsReportedNotHidden() async throws {
        let client = FakeServerClient(reply: .failure(ServerError.unauthorized))
        await #expect(throws: ServerError.self) {
            try await DefaultTracesService(client: client, baseURL: baseURL).loadTurn(traceId: "x", accessToken: "stale")
        }
    }
    
    // ---- the layout ----
    
    @Test func barsSitAtTheirShareOfTheTurn() throws {
        let steps = [try step("route", start: 0, duration: 1000), try step("tool:get_accounts", start: 1000, duration: 2000)]
        let bars = TimelineLayout.bars(for: steps, totalMilliseconds: 10_000)
        #expect(bars.count == 2)
        #expect(bars[0].start == 0.0)
        #expect(bars[0].width == 0.1)
        #expect(bars[1].start == 0.1)
        #expect(bars[1].width == 0.2)
    }
    
    @Test func aVeryShortStepStillGetsABarYouCanSee() throws {
        let bars = TimelineLayout.bars(for: [try step("tool:get_accounts", start: 300, duration: 13)], totalMilliseconds: 9000)
        #expect(bars[0].width == TimelineLayout.minimumWidth)
    }
    
    @Test func aBarIsCutAtTheEndOfTheTurn() throws {
        let bars = TimelineLayout.bars(for: [try step("route", start: 9000, duration: 5000)], totalMilliseconds: 10_000)
        #expect(bars[0].start == 0.9)
        #expect(abs(bars[0].start + bars[0].width - 1.0) < 1e-9)
    }
    
    @Test func aStepStartingAfterTheEndSitsAtTheEdgeWithNoWidth() throws {
        let bars = TimelineLayout.bars(for: [try step("route", start: 12_000, duration: 10)], totalMilliseconds: 10_000)
        #expect(bars[0].start == 1.0)
        #expect(bars[0].width == 0.0)
    }
    
    @Test func aTurnOfNoLengthHasNoBarsAndNoMarker() throws {
        let steps = [try step("route", start: 0, duration: 0), try step("first_word", start: 0, duration: 0)]
        #expect(TimelineLayout.bars(for: steps, totalMilliseconds: 0).isEmpty)
        #expect(TimelineLayout.firstWordPosition(in: steps, totalMilliseconds: 0) == nil)
    }
    
    @Test func theFirstWordIsAMarkerNotABar() throws {
        let steps = [try step("route", start: 0, duration: 300), try step("first_word", start: 0, duration: 4500)]
        let bars = TimelineLayout.bars(for: steps, totalMilliseconds: 9000)
        #expect(bars.map(\.step.name) == ["route"])
        #expect(TimelineLayout.firstWordPosition(in: steps, totalMilliseconds: 9000) == 0.5)
    }
    
    @Test func noFirstWordMeansNoMarker() throws {
        let steps = [try step("route", start: 0, duration: 300)]
        #expect(TimelineLayout.firstWordPosition(in: steps, totalMilliseconds: 9000) == nil)
    }
}
