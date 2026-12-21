import SwiftUI

@main
struct AskLedgerApp: App {
    @State private var session = AppSession()
    private let client = URLSessionServerClient()
    private let sessionStore = UserDefaultsSessionStore()
    
    var body: some Scene {
        WindowGroup {
            RootView(session: session,
                     loginService:
                        LedgerLoginService(baseAddress: ServerAddresses.ledgerCore, client: client),
                     assistantService: LedgerAssistantService(baseURL: ServerAddresses.assistant, client: client),
                     feedbackService: DefaultFeedbackService(client: client, baseURL: ServerAddresses.assistant),
                     actionsService: DefaultActionsService(client: client, baseURL: ServerAddresses.assistant),
                     tracesService: DefaultTracesService(client: client, baseURL: ServerAddresses.assistant),
                     accountService: DefaultAccountService(client: client, baseURL: ServerAddresses.ledgerCore),
                     moneyMovementService: DefaultMoneyMovementService(client: client, baseURL: ServerAddresses.ledgerCore),
                     confirmer: LocalAuthenticationConfirmer(),
                     sessionStore: sessionStore
            )
        }
    }
}

private struct RootView: View {
    let session: AppSession
    let loginService: LoginService
    let assistantService: AssistantService
    let feedbackService: FeedbackService
    let actionsService: ActionsService
    let tracesService: TracesService
    let accountService: AccountService
    let moneyMovementService: MoneyMovementService
    let confirmer: Confirmer
    let sessionStore: SessionStore
    
    var body: some View {
        if let token = session.accessToken {
            let onLoginExpired = { sessionStore.clear(); session.end() }
            
            SignedInTabsView(
                makeHomeViewModel: { HomeViewModel(accountService: accountService, moneyMovementService: moneyMovementService, accessToken: token, onLoginExpired: onLoginExpired) },
                makeChatModel: { ChatViewModel(assistant: assistantService, feedbackService: feedbackService, actionsService: actionsService, confirmer: confirmer, accessToken: token, sessionStore: sessionStore, onLoginExpired: onLoginExpired) },
                            makeRecentTurnsViewModel: { RecentTurnsViewModel(tracesService: tracesService, accessToken: token, onLoginExpired: onLoginExpired) },
                            makeTurnDetailViewModel: { TurnDetailViewModel(traceId: $0, tracesService: tracesService, accessToken: token, onLoginExpired: onLoginExpired) }
                        )
        } else {
            LoginView(viewModel: LoginViewModel(loginService: loginService, onLoggedIn: { session.start(with: $0) }))
        }
    }
}
