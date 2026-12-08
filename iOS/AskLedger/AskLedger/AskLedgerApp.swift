import SwiftUI

@main
struct AskLedgerApp: App {
    @State private var session = AppSession()
    private let client = URLSessionServerClient()
    
    var body: some Scene {
        WindowGroup {
            RootView(session: session,
                     loginService:
                        LedgerLoginService(baseAddress: ServerAddresses.ledgerCore, client: client),
                     assistantService: LedgerAssistantService(baseURL: ServerAddresses.assistant, client: client)
            )
        }
    }
}

private struct RootView: View {
    let session: AppSession
    let loginService: LoginService
    let assistantService: AssistantService
    
    var body: some View {
        if let token = session.accessToken {
            ChatView(viewModel: ChatViewModel(assistant: assistantService, accessToken: token, onLoginExpired: { session.end() }))
        } else {
            LoginView(viewModel: LoginViewModel(loginService: loginService, onLoggedIn: { session.start(with: $0) }))
        }
    }
}
