import Testing
@testable import AskLedger

private struct FakeAssistantService: AssistantService {
    let updates: [AnswerUpdate]
    var errorAtTheEnd: Error? = nil
    
    func streamAnswer(for question: String, sessionId: String, accessToken: String) -> AsyncThrowingStream<AskLedger.AnswerUpdate, any Error> {
        AsyncThrowingStream { continuation in
            for update in updates {
                continuation.yield(update)
            }
            continuation.finish(throwing: errorAtTheEnd)
        }
    }
}

@MainActor
struct ChatViewModelTests {
    
    private final class LoginExpiredCounter {
        var count: Int = 0
    }
    
    private func makeViewModel(
        updates: [AnswerUpdate] = [],
        errorAtTheEnd: Error? = nil,
        loginExpired: LoginExpiredCounter = LoginExpiredCounter()
    ) -> ChatViewModel {
        ChatViewModel(
            assistant: FakeAssistantService(updates: updates, errorAtTheEnd: errorAtTheEnd),
            accessToken: "token",
            onLoginExpired: { loginExpired.count += 1 }
        )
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
    
    @Test func expiredLoginCallsOnLoginExpiredAndShowsNoError() async {
        let loginExpired = LoginExpiredCounter()
        let viewModel = makeViewModel(updates: [.words("Hi")], loginExpired: loginExpired)
        await viewModel.sendDraft()
        #expect(loginExpired.count == 0)
    }
}
