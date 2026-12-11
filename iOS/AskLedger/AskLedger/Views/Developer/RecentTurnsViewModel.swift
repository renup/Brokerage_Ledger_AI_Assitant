import Foundation
import Observation

// The Developer mode list: the customer's recent turns, newest first.
@Observable
@MainActor
final class RecentTurnsViewModel {
    private(set) var turns: [RecentTurn] = []
    private(set) var state: RequestState = .idle
    
    private let tracesService: TracesService
    private let accessToken: String
    private let onLoginExpired: () -> Void
    
    init(tracesService: TracesService, accessToken: String, onLoginExpired: @escaping () -> Void) {
        self.tracesService = tracesService
        self.accessToken = accessToken
        self.onLoginExpired = onLoginExpired
    }
    
    // Loads the list (also used for pull to refresh). A failed reload keeps the turns already on screen
    // and only shows the message, so a bad connection never empties the list.
    func loadRecentTurns() async {
        state = .inProgress
        do {
            turns = try await tracesService.listRecentTurns(accessToken: accessToken)
            state = .succeeded
        } catch ServerError.notReachable {
            state = .failed(message: "Could not reach the assistant. Is it running on port 8001?")
        } catch ServerError.unauthorized {
            // Not a result to show: the screen is sent back to login
            state = .idle
            onLoginExpired()
        } catch {
            state = .failed(message: "Could not load the recent turns")
        }
    }
}
