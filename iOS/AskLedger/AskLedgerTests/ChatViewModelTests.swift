import Testing
@testable import AskLedger
import Foundation

// A stand-in for the real assistant service. It plays back the updates the test gives it, and answers the history
// request with the messages the test gives it, keyed by session id, so a test can show WHICH session was asked for.
private struct FakeAssistantService: AssistantService {
    let updates: [AnswerUpdate]
    var errorAtTheEnd: Error? = nil
    var historyBySessionId:[String: [ChatMessage]] = [:]
    var historyError: Error? = nil
    
    func streamAnswer(for question: String, sessionId: String, accessToken: String) -> AsyncThrowingStream<AskLedger.AnswerUpdate, any Error> {
        AsyncThrowingStream { continuation in
            for update in updates {
                continuation.yield(update)
            }
            continuation.finish(throwing: errorAtTheEnd)
        }
    }
    
    func history(sessionId: String, accessToken: String) async throws -> [ChatMessage] {
        if let historyError { throw historyError }
        return historyBySessionId[sessionId] ?? []
    }
}

// A stand-in for the feedback service. It records every rating sent, and can be told to fail, so tests need no server.
// A class so the test can read what was recorded afterwards.
private final class FakeFeedbackService: FeedbackService {
    var error: Error? = nil
    private(set) var ratingsSent: [(messageId: String, rating: AnswerRating)] = []
    
    func rate(messageId: String, as rating: AskLedger.AnswerRating, sessionId: String, accessToken: String) async throws {
        if let error { throw error }
        ratingsSent.append((messageId, rating))
    }
}

// A stand-in for the actions service. It counts the approvals and rejections it receives, and answers with the
// proposal (or the error) the test chose. A class so the test can read the counts afterwards.
private final class FakeActionsService: ActionsService {
    var outcome: Result<Proposal, Error>
    var waitingProposals: [AskLedger.Proposal] = []
    var listError: Error? = nil
    private(set) var approvalCount = 0
    private(set) var rejectionCount = 0
    
    init(outcome: Result<Proposal, Error>) {
        self.outcome = outcome
    }
    
    func listWaitingProposals(accessToken: String) async throws -> [AskLedger.Proposal] {
        if let listError { throw listError }
        return waitingProposals
    }
    
    func approveProposal(_ proposal: AskLedger.Proposal, accessToken: String) async throws -> AskLedger.Proposal {
        approvalCount += 1
        return try outcome.get()
    }
    
    func rejectProposal(_ proposal: AskLedger.Proposal, accessToken: String) async throws -> AskLedger.Proposal {
        rejectionCount += 1
        return try outcome.get()
    }
}

// A stand-in for Face ID: the test decides whether the customer passes the check
private struct FakeConfirmer: Confirmer {
    let customerIsPresent: Bool
    func confirmCustomerIsPresent(reason: String) async -> Bool { customerIsPresent }
}

// Remembers the session id in memory instead of the phone's real saved data, so tests never touch it.
// A class because save and clear change it and the test must see the change.
private final class FakeSessionStore: SessionStore {
    var sessionId: String?
    var clearCount = 0
    
    init(sessionId: String? = nil, clearCount: Int = 0) {
        self.sessionId = sessionId
        self.clearCount = clearCount
    }
    
    func savedSessionId() -> String? { sessionId }
    func save(sessionId: String) { self.sessionId = sessionId }
    
    func clear() {
        sessionId = nil
        clearCount += 1
    }
}

@MainActor
struct ChatViewModelTests {
    
    // A closure cannot be inspected afterwards, so this counts how often onLoginExpired was called
    private final class LoginExpiredCounter {
        var count: Int = 0
    }
    
    // Builds the real view model on top of fakes. Each test spells out only what it cares about.
    private func makeViewModel(
        updates: [AnswerUpdate] = [],
        errorAtTheEnd: Error? = nil,
        historyBySessionId: [String: [ChatMessage]] = [:],
        historyError: Error? = nil,
        sessionStore: SessionStore = FakeSessionStore(),
        feedbackService: FeedbackService = FakeFeedbackService(),
    actionsService: ActionsService = FakeActionsService(outcome: .failure(ServerError.notReachable)),
        customerIsPresent: Bool = true,
        loginExpired: LoginExpiredCounter = LoginExpiredCounter()
    ) -> ChatViewModel {
        ChatViewModel(
            assistant: FakeAssistantService(updates: updates, errorAtTheEnd: errorAtTheEnd,
                                            historyBySessionId: historyBySessionId, historyError: historyError), feedbackService: feedbackService,
            actionsService: actionsService,
            confirmer: FakeConfirmer(customerIsPresent: customerIsPresent),
            accessToken: "token",
            sessionStore: sessionStore,
            onLoginExpired: { loginExpired.count += 1 }
        )
    }
    
    @Test func firstLaunchSavesANewSessionID() async {
        let store = FakeSessionStore()
        _ = makeViewModel(sessionStore: store)
        #expect(store.sessionId != nil)
    }
    
    @Test func firstLaunchLoadsPreviousSessionHistoryIfAvailable() async {
        let earlier = [ChatMessage(sender: .customer, text: "hi"), ChatMessage(sender: .assistant, text: "Hello!")]
        let store = FakeSessionStore(sessionId: "the-id", clearCount: 0)
        let viewModel = makeViewModel(historyBySessionId: ["the-id": earlier], sessionStore: store)
        await viewModel.loadHistory()
        #expect(viewModel.messages.map(\.text) == ["hi", "Hello!"])
        #expect(viewModel.state == .idle)
    }
    
    @Test func historyFailureShowsAMessage() async {
        let viewModel = makeViewModel(historyError: ServerError.notReachable)
        await viewModel.loadHistory()
        #expect(viewModel.state == .failed(message: "Could not load your earlier messages."))
        #expect(viewModel.messages.isEmpty)
        
    }

    @Test func wordsAreJoinedIntoOneCompleteAnswer() async {
        let viewModel = makeViewModel(updates: [.lookupStarted, .words("You have "), .words("two accounts.")])
        viewModel.draft = "what accounts do i have?"
        await viewModel.sendDraft()
        
        #expect(viewModel.messages.count == 2)
        #expect(viewModel.messages[0].sender == .customer)
        #expect(viewModel.messages[0].text == "what accounts do i have?")
        #expect(viewModel.messages[1].sender == .assistant)
        #expect(viewModel.messages[1].text == "You have two accounts.")
        #expect(viewModel.messages[1].stage == .complete)
        #expect(viewModel.state == .succeeded)
    }
    
    @Test func sourcesAreAttachedToTheAnswer() async {
        let viewModel = makeViewModel(updates: [.words("It takes 3 days."), .sources(["Withdrawals"])])
        viewModel.draft = "how long does it take to withdraw money?"
        await viewModel.sendDraft()
        #expect(viewModel.messages[1].sourceArticles == ["Withdrawals"])
    }
    
    @Test func sendingClearsTheDraft() async {
        let viewModel = makeViewModel(updates: [.words("Hi")])
        viewModel.draft = "hello"
        await viewModel.sendDraft()
        #expect(viewModel.draft.isEmpty)
    }
    
    @Test(arguments: ["", " ", "\n"])
    func blankDraftSendsNothing(draft: String) async {
        let viewModel = makeViewModel(updates: [.words("Hi")])
        viewModel.draft = draft
        await viewModel.sendDraft()
        #expect(viewModel.messages.isEmpty)
        #expect(viewModel.state == .idle)
    }
    
    @Test func failedEventShowsTheMessageAndRemvovesTheEmptyBubble() async {
        let viewModel = makeViewModel(
            updates: [.lookupStarted, .failed(message: "Busy, try again")]
            )
        viewModel.draft = "what is my balance?"
        await viewModel.sendDraft()
        #expect(viewModel.messages.count == 1)
        #expect(viewModel.state == .failed(message: "Busy, try again"))
        #expect(viewModel.messages[0].sender == .customer)
    }
    
    @Test func serverDownShowsTheCouldNotReachMessageAndRemovesTheEmptyBubble() async {
        let viewModel = makeViewModel(errorAtTheEnd: ServerError.unexpectedStatus(500))
        viewModel.draft = "Hi"
        await viewModel.sendDraft()
        #expect(viewModel.messages.count == 1)
        #expect(viewModel.state == .failed(message: "Something went wrong. Please try again."))
        #expect(viewModel.messages[0].sender == .customer)
    }
    
    @Test func failureAfterSomeWordsKeepsTheWords() async {
        let viewModel = makeViewModel(updates: [.words("You have two ")], errorAtTheEnd: ServerError.notReachable)
        viewModel.draft = "what accounts do i have?"
        
        await viewModel.sendDraft()
        #expect(viewModel.messages.count == 2)
        #expect(viewModel.messages[1].text == "You have two ")
        #expect(viewModel.state == .failed(message: "Could not reach the assistant. Is it running on port 8001?"))
    }
    
    @Test func historyWithAnExpiredLoginCallsOnLoginExpired() async {
        let loginExpired = LoginExpiredCounter()
        let viewModel = makeViewModel(historyError: ServerError.unauthorized, loginExpired: loginExpired)
        await viewModel.loadHistory()
        #expect(loginExpired.count == 1)
        #expect(viewModel.state == .idle)
    }

    @Test func expiredLoginWhileSendingCallsOnLoginExpiredAndShowsNoError() async {
        let loginExpired = LoginExpiredCounter()
        let viewModel = makeViewModel(errorAtTheEnd: ServerError.unauthorized, loginExpired: loginExpired)
        viewModel.draft = "hello"
        await viewModel.sendDraft()
        #expect(loginExpired.count == 1)
        #expect(viewModel.state == .idle)
    }
    
    // MARK: Thumbs feedback
    
    // Sends one question and gets back a finished, saved answer (server id "m1"), ready to be rated
    private func viewModelWithThumbFeedback(feedbackService: FeedbackService, loginExpired: LoginExpiredCounter = LoginExpiredCounter()) async -> ChatViewModel {
        let viewModel = makeViewModel(updates: [.words("Hi"), .finished(messageId: "m1")], feedbackService: feedbackService, loginExpired: loginExpired)
        viewModel.draft = "hello"
        await viewModel.sendDraft()
        return viewModel
    }
    
    @Test func finishedEventStoresTheServerIdOnTheAnswer() async {
        let viewModel = await viewModelWithThumbFeedback(feedbackService: FakeFeedbackService())
        // messages[0] is the customer's question, messages[1] is the answer that carries the id
        #expect(viewModel.messages[1].serverId == "m1")
    }
    
    // The answer shows the thumb at once and the server is told about it
    @Test func thumbShowsAndIsSentToTheServer() async {
        let feedbackService = FakeFeedbackService()
        let viewModel = await viewModelWithThumbFeedback(feedbackService: feedbackService)
        await viewModel.rate(viewModel.messages[1], as: .up)
        
        #expect(feedbackService.ratingsSent.count == 1)
        #expect(feedbackService.ratingsSent.first?.messageId == "m1")
        #expect(feedbackService.ratingsSent.first?.rating == .up)
    }
    
    @Test func changingTheThumbSendsTheNewOne() async {
        let feedbackService = FakeFeedbackService()
        let viewModel = await viewModelWithThumbFeedback(feedbackService: feedbackService)
        await viewModel.rate(viewModel.messages[1], as: .up)
        await viewModel.rate(viewModel.messages[1], as: .down)
        
        #expect(feedbackService.ratingsSent.count == 2)
        #expect(feedbackService.ratingsSent.map(\.rating) == [.up, .down])
    }
    
    @Test func tappingTheSameThumbSendsNothing() async {
        let feedbackService = FakeFeedbackService()
        let viewModel = await viewModelWithThumbFeedback(feedbackService: feedbackService)
        await viewModel.rate(viewModel.messages[1], as: .down)
        await viewModel.rate(viewModel.messages[1], as: .down)

        #expect(feedbackService.ratingsSent.count == 1)
        #expect(feedbackService.ratingsSent.map(\.rating) == [.down])
    }
    
    // The thumb appears at once, so a rejected rating must take it back, or the screen would claim something untrue
    @Test func thumbIsTakenBackWhenTheServerRejectsIt() async {
        let feedbackService = FakeFeedbackService()
        let viewModel = await viewModelWithThumbFeedback(feedbackService: feedbackService)
        feedbackService.error = ServerError.notReachable
        await viewModel.rate(viewModel.messages[1], as: .up)
        #expect(viewModel.messages[1].rating == nil)
        #expect(viewModel.state == .failed(message: "Could not save your rating."))
    }
    
    // An expired login while rating also takes the thumb back (and sends the customer to login)
    @Test func ratingIsNotStoredWhenLoginExpired() async {
        let feedbackService = FakeFeedbackService()
        feedbackService.error = ServerError.unauthorized
        let viewModel = await viewModelWithThumbFeedback(feedbackService: feedbackService, loginExpired: LoginExpiredCounter())
        await viewModel.rate(viewModel.messages[1], as: .up)
        #expect(viewModel.messages[1].rating == nil)
    }
    
    // The customer's own message has no server id, so it cannot be rated
    @Test func aMessageWithoutAServerIdCannotBeRated() async {
        let feedbackService = FakeFeedbackService()
        let viewModel = await viewModelWithThumbFeedback(feedbackService: feedbackService)
        await viewModel.rate(viewModel.messages[0], as: .up)
        #expect(viewModel.messages[0].rating == nil)
        #expect(feedbackService.ratingsSent.isEmpty)
    }
    
    // MARK: Proposals (the approval cards)
    
    // A proposal as the server sends it, in the given status ("proposed", "executed", "failed", "rejected")
    private func makeProposal(status: String, failureReason: String? = nil) throws -> Proposal {
        let result = failureReason.map { #"{"reason": "\#($0)"}"# } ?? "null"
        return try Data(#"{"action_id": "a1", "summary": "Resend transfer #7", "status": "\#(status)", "result": \#(result)}"#.utf8)
            .decoded(as: Proposal.self)
    }
    
    // A view model whose last answer holds one waiting proposal, as after the customer asked for a change.
    // `afterwards` is what the server will say when the customer decides.
    private func makeViewModelShowingProposal(
        afterwards: Result<Proposal, Error>,
        customerIsPresent: Bool = true,
        loginExpired: LoginExpiredCounter = LoginExpiredCounter(),
        actions: FakeActionsService? = nil) async throws -> (viewModel: ChatViewModel, actions: FakeActionsService) {
        let actions = actions ?? FakeActionsService(outcome: afterwards)
        let waiting = try makeProposal(status: "proposed")
        let viewModel = makeViewModel(updates: [.words("Prepared."), .approvalRequested(waiting), .finished(messageId: "m1")], actionsService: actions, customerIsPresent: customerIsPresent, loginExpired: loginExpired)
        
        viewModel.draft = "Please retry my transfer"
        await viewModel.sendDraft()
        return (viewModel, actions)
    }
    
    // The one proposal on the latest answer; stops the test if there is none
    private func shownProposal(in viewModel: ChatViewModel) throws -> Proposal {
        try #require(viewModel.messages.last?.proposals.first)
    }
    
    @Test func proposedChangeAppearsOnTheAnswer() async throws {
        let (viewModel, _) = try await makeViewModelShowingProposal(afterwards: .success(try makeProposal(status: "executed")))
        #expect(viewModel.messages.last?.proposals.map(\.id) == ["a1"])
        #expect(try shownProposal(in: viewModel).status == .proposed)
    }
    
    @Test func approvingShowsTheOutcome() async throws {
        let (viewModel, actions) = try await makeViewModelShowingProposal(afterwards: .success(try makeProposal(status: "executed")))
        await viewModel.approve(try shownProposal(in: viewModel))
        #expect(viewModel.messages.last?.proposals.map(\.id) == ["a1"])
        #expect(actions.approvalCount == 1)
        #expect(viewModel.proposalIdsBeingDecided.isEmpty)
        #expect(try shownProposal(in: viewModel).status == .executed)
    }
    
    // The server answers 200 even when the change could not run: the card shows the reason it gave
    @Test func approvedChangeThatFailedShowsTheReason() async throws {
        let failed = try makeProposal(status: "failed", failureReason: "Transfer already completed")
        let (viewModel, _) = try await makeViewModelShowingProposal(afterwards: .success(failed))
        await viewModel.approve(try shownProposal(in: viewModel))
        #expect(try shownProposal(in: viewModel).failureReason == "Transfer already completed")
        #expect(try shownProposal(in: viewModel).status == .failed)
    }
    
    // Face ID not passed: nothing is sent, and the card still waits for the customer
    @Test func approvingWithoutFaceIdSendsNothing() async throws {
        let (viewModel, actions) = try await makeViewModelShowingProposal(afterwards: .success(try makeProposal(status: "executed")), customerIsPresent: false)
        await viewModel.approve(try shownProposal(in: viewModel))
        #expect(actions.approvalCount == 0)
        #expect(try shownProposal(in: viewModel).status == .proposed)
    }
    
    // Saying no cannot hurt the account, so it needs no Face ID: the rejection is sent even when the check fails
    @Test func rejectingNeedsNoFaceID() async throws {
        let (viewModel, actions) = try await makeViewModelShowingProposal(afterwards: .success(try makeProposal(status: "rejected")), customerIsPresent: false)
        await viewModel.reject(try shownProposal(in: viewModel))
        #expect(actions.rejectionCount == 1)
        #expect(try shownProposal(in: viewModel).status == .rejected)
    }
    
    // If the server could not be reached the screen must not claim a decision: the card stays as it was
    @Test func unreachableServerLeavesTheCardWaiting() async throws {
        let (viewModel, _) = try await makeViewModelShowingProposal(afterwards: .failure(ServerError.notReachable))
        await viewModel.approve(try shownProposal(in: viewModel))
        #expect(try shownProposal(in: viewModel).status == .proposed)
        #expect(viewModel.state == .failed(message: "Could not send your decision. Please try again."))
    }
    
    @Test func expiredLoginWhileDecidingSendsTheCustomerToLogin() async throws {
        let loginExpired = LoginExpiredCounter()
        let (viewModel, _) = try await makeViewModelShowingProposal(afterwards: .failure(ServerError.unauthorized), loginExpired: loginExpired)
        await viewModel.reject(try shownProposal(in: viewModel))
        #expect(loginExpired.count == 1)
    }
    
    // Once decided, a card can not be decided again (a second tap or the other button does nothing)
    @Test func decidedProposalCannotBeDecidedAgain() async throws {
        let (viewModel, actions) = try await makeViewModelShowingProposal(afterwards: .success(try makeProposal(status: "executed")))
        await viewModel.approve(try shownProposal(in: viewModel))
        await viewModel.approve(try shownProposal(in: viewModel))
        await viewModel.reject(try shownProposal(in: viewModel))
        #expect(actions.approvalCount == 1)
        #expect(actions.rejectionCount == 0)
        #expect(try shownProposal(in: viewModel).status == .executed)
    }
    
    // MARK: Waiting proposals on launch
    
    @Test func waitingProposalsAppearInOneBubbleAtTheEnd() async throws {
        let actions = FakeActionsService(outcome: .failure(ServerError.notReachable))
        actions.waitingProposals = [try makeProposal(status: "proposed")]
        let viewModel = makeViewModel(actionsService: actions)
        await viewModel.showWaitingProposals()
        let bubble = try #require(viewModel.messages.last)
        #expect(viewModel.messages.count == 1)
        #expect(bubble.sender == .assistant)
        #expect(bubble.proposals.map(\.id) == ["a1"])
    }
    
    @Test func waitingProposalsComeAfterEarlierMessages() async throws {
        let earlier = [ChatMessage(sender: .customer, text: "hi"), ChatMessage(sender: .assistant, text: "hello")]
        let actions = FakeActionsService(outcome: .failure(ServerError.notReachable))
        actions.waitingProposals = [try makeProposal(status: "proposed")]
        let viewModel = makeViewModel(historyBySessionId:["the-id": earlier], sessionStore: FakeSessionStore(sessionId: "the-id"), actionsService: actions)
        await viewModel.loadHistory()
        await viewModel.showWaitingProposals()
        #expect(viewModel.messages.count == 3)
        #expect(Array(viewModel.messages.map(\.text).prefix(2)) == ["hi", "hello"])
        #expect(viewModel.messages.last?.proposals.map(\.id) == ["a1"])
    }
    
    @Test func proposalAlreadyShownOnTheScreenIsNotShownAgain() async throws {
        let actions = FakeActionsService(outcome: .failure(ServerError.notReachable))
        actions.waitingProposals = [try makeProposal(status: "proposed")]
        let (viewModel, _) = try await makeViewModelShowingProposal(afterwards: .failure(ServerError.notReachable), actions: actions)
        let messages = viewModel.messages
        await viewModel.showWaitingProposals()
        #expect(viewModel.messages.count == messages.count)
    }
    
    @Test func nothingWaitingAddsNoBubble() async throws {
        let viewModel = makeViewModel()
        await viewModel.showWaitingProposals()
        #expect(viewModel.messages.isEmpty)
    }
    
    // If the check fails, the earlier messages stay on screen and the customer is told about the problem
    @Test func failedCheckForWaitingProposalsKeepsTheHistory() async {
        let earlier = [ChatMessage(sender: .customer, text: "hi"), ChatMessage(sender: .assistant, text: "hello")]
        let actions = FakeActionsService(outcome: .failure(ServerError.notReachable))
        actions.listError = ServerError.notReachable
        let viewModel = makeViewModel(historyBySessionId: ["the-id": earlier], sessionStore: FakeSessionStore(sessionId: "the-id"), actionsService: actions)
        await viewModel.loadHistory()
        await viewModel.showWaitingProposals()
        #expect(viewModel.messages.map(\.text) == ["hi", "hello"])
        #expect(viewModel.state == .failed(message: "Could not check for changes waiting for your approval"))
    }
    
    @Test func expiredLoginWhileCheckingWaitingProposalsSendsTheCustomerToLogin() async {
        let loginExpired = LoginExpiredCounter()
        let actions = FakeActionsService(outcome: .failure(ServerError.notReachable))
        actions.listError = ServerError.unauthorized
        let viewModel = makeViewModel(actionsService: actions, loginExpired: loginExpired)
        await viewModel.showWaitingProposals()
        #expect(loginExpired.count == 1)
    }
}



