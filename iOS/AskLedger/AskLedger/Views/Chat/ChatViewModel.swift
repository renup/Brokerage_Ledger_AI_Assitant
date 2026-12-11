import Foundation
import Observation

@Observable
@MainActor
final class ChatViewModel {
    private(set) var messages: [ChatMessage] = []
    private(set) var state: RequestState = .idle
    // Proposals whose decision is on its way to the server: the card disables its buttons for these (no double taps)
    private(set) var proposalIdsBeingDecided: Set<String> = []
    
    var draft = ""
    
    private let assistant: AssistantService
    private let feedbackService: FeedbackService
    private let actionsService: ActionsService
    private let confirmer: Confirmer
    private let accessToken: String
    private let sessionStore: SessionStore
    private let sessionId: String
    private let onLoginExpired: () -> Void
    
    init(assistant: AssistantService, feedbackService: FeedbackService, actionsService: ActionsService, confirmer: Confirmer, accessToken: String, sessionStore: SessionStore, onLoginExpired: @escaping () -> Void) {
        self.assistant = assistant
        self.feedbackService = feedbackService
        self.actionsService = actionsService
        self.confirmer = confirmer
        self.accessToken = accessToken
        self.sessionStore = sessionStore
        // Same conversation as last time if one was saved, otherwise a new one that is saved for next launch
        self.sessionId = sessionStore.savedSessionId() ?? UUID().uuidString
        sessionStore.save(sessionId: sessionId)
        self.onLoginExpired = onLoginExpired
    }
    
    func sendDraft() async {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, state != .inProgress else { return }
        draft = ""
        messages.append(ChatMessage(sender: .customer, text: question))
        messages.append(ChatMessage(sender: .assistant, text: "", stage: .waiting))
        
        let answerPosition = messages.count - 1
        state = .inProgress
        // When the reply ends with no words (server unreachable, or a failure before any text), drop the empty
        // bubble so only the error line shows. Safe by position: only one answer streams at a time (state guard above).
        defer {
            if messages[answerPosition].text.isEmpty && messages[answerPosition].proposals.isEmpty {
                messages.remove(at: answerPosition)
            } else {
                messages[answerPosition].stage = .complete
            }
        }
        
        do {
            let updates = assistant.streamAnswer(for: question, sessionId: sessionId, accessToken: accessToken)
            for try await update in updates {
                switch update {
                case .lookupStarted:
                    messages[answerPosition].stage = .lookingUp
                case .words(let words):
                    messages[answerPosition].stage = .writing
                    messages[answerPosition].text += words
                case .sources(let articles):
                    messages[answerPosition].sourceArticles = articles
                case .failed(let message):
                    state = .failed(message: message)
                    return
                case .finished(messageId: let messageId):
                    messages[answerPosition].serverId = messageId
                case .approvalRequested(let proposal):
                    messages[answerPosition].proposals.append(proposal)
                }
            }
            state = .succeeded
        } catch ServerError.unauthorized {
            // Not a result to show: the screen is sent back to login
            state = .idle
            onLoginExpired()
        } catch ServerError.notReachable {
            state = .failed(message: "Could not reach the assistant. Is it running on port 8001?")
        } catch {
            state = .failed(message: "Something went wrong. Please try again.")
        }
    }
    
    // Thumbs up or down on a finished answer. The thumb shows at once and is taken back if the server does not accept it
    // (so the screen never claims a rating the server does not have). Does nothing for a message without a server id
    // (the customer's own messages, or an answer not saved yet) or when that thumb is already chosen.
    func rate(_ message: ChatMessage, as rating: AnswerRating) async {
        guard let serverId = message.serverId,
              let position = messages.firstIndex(where: {$0.id == message.id }),
              messages[position].rating != rating else { return }
        let previousRating = messages[position].rating
        messages[position].rating = rating
        do {
            try await feedbackService.rate(messageId: serverId, as: rating, sessionId: sessionId, accessToken: accessToken)
        } catch ServerError.unauthorized {
            messages[position].rating = previousRating
            onLoginExpired()
        } catch {
            messages[position].rating = previousRating
            state = .failed(message: "Could not save your rating.")
        }
    }
    
    // Runs once when the chat opens, after the history is shown. The server does not say which message a
    // waiting proposal came from, so they all go into ONE new bubble at the end. A proposal already on the
    // screen is skipped so it never appears twice. A failed check keeps the history and shows a message.
    func showWaitingProposals() async {
        do {
            let waiting = try await actionsService.listWaitingProposals(accessToken: accessToken)
            let idsAlreadyShown = Set(messages.flatMap(\.proposals).map(\.id))
            let notShownYet = waiting.filter { !idsAlreadyShown.contains($0.id) }
            guard !notShownYet.isEmpty else { return }
            messages.append(ChatMessage(sender: .assistant, text: "You still have changes waiting for your approval. Nothing is done until you approve.", proposals: notShownYet))
        } catch ServerError.unauthorized {
            onLoginExpired()
        } catch {
            state = .failed(message: "Could not check for changes waiting for your approval")
        }
    }
    
    // Only a proposal still waiting, and not already being sent, can be decided
    private func canDecide(_ proposal: Proposal) -> Bool {
        proposal.status == .proposed && !proposalIdsBeingDecided.contains(proposal.id)
    }
    
    // Sends one decision and puts the server's updated proposal in place of the old one. A failed request leaves the
    // card as it was (still waiting) and shows a message, so the screen never claims a decision the server does not have.
    private func sendDecision(for proposal: Proposal, using send: () async throws -> Proposal) async {
        proposalIdsBeingDecided.insert(proposal.id)
        defer { proposalIdsBeingDecided.remove(proposal.id) }
        do {
            replaceProposal(try await send())
        } catch ServerError.unauthorized {
            onLoginExpired()
        } catch {
            state = .failed(message: "Could not send your decision. Please try again.")
        }
    }
    
    // Finds the message that holds this proposal (matched by its server id) and swaps in the newer version
    private func replaceProposal(_ updated: Proposal) {
        for messagePosition in messages.indices {
            if let proposalPosition = messages[messagePosition].proposals.firstIndex(where: {updated.id == $0.id}) {
                messages[messagePosition].proposals[proposalPosition] = updated
                return
            }
        }
    }
    
    // The customer taps Approve. Face ID comes first: no proof, no request to the server. The card then shows what the
    // server says happened: done, or failed with the reason (the server answers 200 either way).
    func approve(_ proposal: Proposal) async {
        guard canDecide(proposal) else { return }
        guard await confirmer.confirmCustomerIsPresent(reason: proposal.summary) else { return }
        await sendDecision(for: proposal) {
            try await actionsService.approveProposal(proposal, accessToken: accessToken)
        }
    }
    
    // Loads the earlier messages of this conversation when the screen opens. A brand-new conversation gives an empty list.
    func loadHistory() async {
        state = .inProgress
        do {
            messages = try await assistant.history(sessionId: sessionId, accessToken: accessToken)
            state = .idle
        } catch ServerError.unauthorized {
            state = .idle
            onLoginExpired()
        } catch {
            state = .failed(message: "Could not load your earlier messages.")
        }
    }
    
    // The customer taps Reject. No Face ID: saying no cannot hurt the account.
    func reject(_ proposal: Proposal) async {
        guard canDecide(proposal) else { return }
        await sendDecision(for: proposal) {
            try await actionsService.rejectProposal(proposal, accessToken: accessToken)
        }
    }
    
    
}
