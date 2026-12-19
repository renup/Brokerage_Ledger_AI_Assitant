import Foundation
import Observation

// One turn's timeline. Opened from the list, or from "how was this answered?" under an answer.
@Observable
@MainActor
final class TurnDetailViewModel {
    // nil until the turn has loaded
    private(set) var detail: TurnDetail?
    private(set) var state: RequestState = .idle
    
    private let traceId: String
    private let tracesService: TracesService
    private let accessToken: String
    private let onLoginExpired: () -> Void
    
    init(traceId: String, tracesService: TracesService, accessToken: String, onLoginExpired: @escaping () -> Void) {
        self.traceId = traceId
        self.tracesService = tracesService
        self.accessToken = accessToken
        self.onLoginExpired = onLoginExpired
    }
    
    // The bars the timeline draws; empty until the turn has loaded
    var bars: [TimelineBar] {
        guard let detail else { return [] }
        return TimelineLayout.bars(for: detail.steps, totalMilliseconds: detail.turn.totalMilliseconds)
    }
    
    // Where the first-word marker goes (fraction of the turn); nil if the turn has none
    var firstWordPosition: Double? {
        guard let detail else { return nil }
        return TimelineLayout.firstWordPosition(in: detail.steps, totalMilliseconds: detail.turn.totalMilliseconds)
    }
    
    // The parts of a multi-request message, each with its lookups. Empty for a one-part message, which needs no breakdown.
    var parts: [TurnPart] {
        guard let detail else { return [] }
        let parts = TurnParts.parts(in: detail.steps)
        return parts.count > 1 ? parts : []
    }
    
    func loadTurn() async {
        state = .inProgress
        do {
            detail = try await tracesService.loadTurn(traceId: traceId, accessToken: accessToken)
            state = .succeeded
        } catch ServerError.unauthorized {
            // Not a result to show: the screen is sent back to login
            state = .idle
            onLoginExpired()
        } catch ServerError.notReachable {
            state = .failed(message: "Could not reach assistant. Is it running on port 8001?")
        } catch {
            state = .failed(message: "Could not load this turn")
        }
    }
}
