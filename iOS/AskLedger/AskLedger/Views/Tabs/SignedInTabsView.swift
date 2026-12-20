import SwiftUI

// What a signed-in customer sees: a tab bar with Home and Ask Ledger. The Developer tab exists only in debug builds.
// It takes functions that make each screen's view model, so it knows nothing about services or tokens.
struct SignedInTabsView: View {
    private enum Tab {
        case home, ask, developer
    }
    let makeChatModel: () -> ChatViewModel
    let makeRecentTurnsViewModel: () -> RecentTurnsViewModel
    let makeTurnDetailViewModel: (String) -> TurnDetailViewModel
    
    @State private var selectedTab: Tab = .ask
    
    var body: some View {
        TabView(selection: $selectedTab) {
            // Placeholder until the Home screen is built
            NavigationStack {
                ContentUnavailableView("Home is coming next", systemImage: "house")
                    .navigationTitle("Home")
            }
            .tabItem{ Label("Home", systemImage: "house") }
            .tag(Tab.home)
            
            NavigationStack {
                ChatView(viewModel: makeChatModel())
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
