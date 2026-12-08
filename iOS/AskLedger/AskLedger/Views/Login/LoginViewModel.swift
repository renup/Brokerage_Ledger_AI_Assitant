import Foundation
import Observation

@Observable
@MainActor
final class LoginViewModel {
    var email: String = "maya.patel@example.com"
    var password: String = "demo1234"
    private(set) var state: RequestState = .idle
    
    private let loginService: LoginService
    private let onLoggedIn: (String) -> Void
    
    var canSubmit: Bool {
        !state.isInProgress && !email.isEmpty && !password.isEmpty
    }
    
    init(loginService: LoginService, onLoggedIn: @escaping (String) -> Void) {
        self.loginService = loginService
        self.onLoggedIn = onLoggedIn
    }
    
    func login() async {
        state = .inProgress
        do {
            let token = try await loginService.logIn(email: email, password: password)
            state = .succeeded
            onLoggedIn(token)
        } catch ServerError.unauthorized {
            state = .failed(message: "Wrong email or password")
        } catch ServerError.notReachable {
            state = .failed(message: "Could not reach server. Is it running on port 8000")
        } catch {
            state = .failed(message: "Something went wrong. Please try again")
        }
    }
    
    
}
