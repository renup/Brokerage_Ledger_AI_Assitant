import Testing
import Foundation
@testable import AskLedger

// Tests the cost text shown on each turn and model call in Developer mode, and how the server's cost is read.
struct CostTextTests {
    @Test func noCostIsZeroDollars() {
        #expect(CostText.shortText(dollars: 0) == "$0")
    }
    
    @Test func aTypicalTurnShowsFourDecimals() {
        #expect(CostText.shortText(dollars: 0.000314) == "$0.0003")
        #expect(CostText.shortText(dollars: 0.6) == "$0.6000")
    }
    
    @Test func lessThanTheSmallestShownAmountSaysSo() {
        #expect(CostText.shortText(dollars: 0.00001) == "< $0.0001")
    }
    
    // The server sends the turn's total and a cost on each model call
    @Test func theServersCostIsReadOnTheTurnAndOnModelSteps() throws {
        let json = """
        {"trace_id": "t1", "session_id": "s1", "route": "account", "outcome": "answered", "total_ms": 900,
         "created_at": "2026-12-11T19:28:41.734736Z", "estimated_cost_usd": 0.0004,
         "steps": [{"name": "model:answer", "started_at_ms": 0, "duration_ms": 500, "attributes": {}, "estimated_cost_usd": 0.0004},
                   {"name": "route", "started_at_ms": 500, "duration_ms": 20, "attributes": {}, "estimated_cost_usd": null}]}
        """
        let detail = try Data(json.utf8).decoded(as: TurnDetail.self)
        #expect(detail.turn.estimatedCostDollars == 0.0004)
        #expect(detail.steps.map(\.estimatedCostDollars) == [0.0004, nil])
        #expect(detail.steps[0].title == "Model: answer")
    }
    
    // A server that does not send a cost yet (an older one) reads as nothing spent, not as a broken list
    @Test func aTurnWithoutACostReadsAsZero() throws {
        let json = """
        {"trace_id": "t1", "session_id": "s1", "route": "account", "outcome": "answered", "total_ms": 900, "created_at": "2026-12-11T19:28:41.734736Z"}
        """
        #expect(try Data(json.utf8).decoded(as: RecentTurn.self).estimatedCostDollars == 0)
    }
}
