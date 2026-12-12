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
    let confirmer: Confirmer
    let sessionStore: SessionStore
    
    // The Developer mode sheet (the button that opens it exists only in debug builds)
    @State private var showingDeveloperTools = false
    
    var body: some View {
        if let token = session.accessToken {
            let onLoginExpired = { sessionStore.clear(); session.end() }
            
            NavigationStack {
                ChatView(viewModel: ChatViewModel(assistant: assistantService, feedbackService: feedbackService, actionsService: actionsService, confirmer: confirmer, accessToken: token, sessionStore: sessionStore, onLoginExpired: onLoginExpired))
                    .navigationTitle("Ask Ledger")
                    .navigationBarTitleDisplayMode(.inline)
                    // The wrench exists only in debug builds, so customers never see Developer mode
                    #if DEBUG
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Developer", systemImage: "wrench.and.screwdriver") {
                                showingDeveloperTools = true
                            }
                        }
                    }
                    #endif
            }
            .sheet(isPresented: $showingDeveloperTools) {
                NavigationStack {
                    RecentTurnsView(viewModel: RecentTurnsViewModel(tracesService: tracesService, accessToken: token, onLoginExpired: onLoginExpired), makeDetailModel: { TurnDetailViewModel(traceId: $0, tracesService: tracesService, accessToken: token, onLoginExpired: onLoginExpired)})
                }
            }
        } else {
            LoginView(viewModel: LoginViewModel(loginService: loginService, onLoggedIn: { session.start(with: $0) }))
        }
    }
}
