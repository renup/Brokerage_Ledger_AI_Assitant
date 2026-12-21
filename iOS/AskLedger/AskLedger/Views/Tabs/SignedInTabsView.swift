import SwiftUI

// What a signed-in customer sees: a tab bar with Home and Ask Ledger. The Developer tab exists only in debug builds.
// It takes the chat and functions that make the other screens' view models, so it knows nothing about services or tokens.
struct SignedInTabsView: View {
    // The one chat, so the Home tab can type into the same chat the Ask tab shows. SwiftUI keeps the first one it is given.
    @State private var chatModel: ChatViewModel
    
    private enum Tab {
        case home, ask, developer
    }
    let makeHomeViewModel: () -> HomeViewModel
    let makeRecentTurnsViewModel: () -> RecentTurnsViewModel
    let makeTurnDetailViewModel: (String) -> TurnDetailViewModel
    
    @State private var selectedTab: Tab = .ask
    
    init(chatModel: ChatViewModel, makeHomeViewModel: @escaping () -> HomeViewModel, makeRecentTurnsViewModel: @escaping () -> RecentTurnsViewModel, makeTurnDetailViewModel: @escaping (String) -> TurnDetailViewModel) {
        _chatModel = State(initialValue: chatModel)
        self.makeHomeViewModel = makeHomeViewModel
        self.makeRecentTurnsViewModel = makeRecentTurnsViewModel
        self.makeTurnDetailViewModel = makeTurnDetailViewModel
    }
    
    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                HomeView(viewModel: makeHomeViewModel(), askAboutFailure: { question in
                    chatModel.draft = question
                    selectedTab = .ask
                })
                .navigationTitle("Home")
            }
            .tabItem{ Label("Home", systemImage: "house") }
            .tag(Tab.home)
            
            NavigationStack {
                ChatView(viewModel: chatModel)
                    .navigationTitle("Ask Ledger")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tabItem { Label("Ask", systemImage: "bubble.left.and.text.bubble.right")}
            .tag(Tab.ask)
            
            // Customers never see Developer mode
            #if DEBUG
            NavigationStack {
                RecentTurnsView(
                    viewModel: makeRecentTurnsViewModel(),
                    makeDetailModel: makeTurnDetailViewModel
                )
                .navigationTitle("Developer")
            }
            .tabItem { Label("Developer", systemImage: "wrench.and.screwdriver") }
            .tag(Tab.developer)
            #endif
        }
    }
}
