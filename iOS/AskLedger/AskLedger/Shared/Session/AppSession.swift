import Foundation
import Observation

@Observable
@MainActor
final class AppSession {
    private(set) var accessToken: String?
    func start(with token: String) {
        accessToken = token
    }
    
    func end() {
        accessToken = nil
    }
}
