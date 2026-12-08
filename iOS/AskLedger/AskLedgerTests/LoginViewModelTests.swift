import Foundation
import Testing
@testable import AskLedger

private struct FakeLoginService: LoginService {
    let result: Result<String, Error>
    
    func logIn(email: String, password: String) async throws -> String {
        try result.get()
    }
}

@MainActor
struct LoginViewModelTests {
    
    private func makeViewModel(
        result: Result<String, Error>,
    onLoggedIn: @escaping (String) -> Void = { _ in }
    ) -> LoginViewModel {
        LoginViewModel(loginService: FakeLoginService(result: result), onLoggedIn: onLoggedIn)
    }
    
    @Test func successHandsTheTokenToTheCallerAndSucceeds() async {
        var tokenReceived: String?
        
        let viewModel = makeViewModel(result: .success("a-token"), onLoggedIn: { tokenReceived = $0 })
        
        await viewModel.login()
        
        #expect(tokenReceived == "a-token")
        #expect(viewModel.state == .succeeded)
    }
    
    @Test func wrongPasswordShowsWrongPasswordMessage() async {
        let viewModel = makeViewModel(result: .failure(ServerError.unauthorized))
        await viewModel.login()
        #expect(viewModel.state == .failed(message: "Wrong email or password"))
    }
    
    @Test func serverDownShowsTheCouldnotReachMessage() async {
        let viewModel = makeViewModel(result: .failure(ServerError.notReachable))
        await viewModel.login()
        #expect(viewModel.state == .failed(message: "Could not reach server. Is it running on port 8000"))
    }
    @Test func anyOtherFailureShowsTheGenericMessage() async {
        let viewModel = makeViewModel(result: .failure(ServerError.unexpectedStatus(500)))
        await viewModel.login()
        #expect(viewModel.state == .failed(message: "Something went wrong. Please try again"))
    }
    
    @Test func failureDoesNotCallTheOnLoggedIn() async {
        var onLoggedInCalled = false
        let viewModel = makeViewModel(result: .failure(ServerError.unexpectedStatus(500)), onLoggedIn: { _ in
            onLoggedInCalled = true
        })
        await viewModel.login()
        #expect(!onLoggedInCalled)
    }
    
    @Test func cannotSubmitWithEmptyEmailAndPassword() {
        let viewModel = makeViewModel(result: .success("x"))
        viewModel.email = ""
        #expect(viewModel.canSubmit == false)
        viewModel.password = ""
        #expect(viewModel.canSubmit == false)
    }
}
