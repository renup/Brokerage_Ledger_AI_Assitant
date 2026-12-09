import Foundation
import Observation

@Observable
@MainActor
final class ChatViewModel {
    private(set) var messages: [ChatMessage] = []
    private(set) var state: RequestState = .idle
    
    var draft = ""
    
    private let assistant: AssistantService
    private let feedbackService: FeedbackService
    private let accessToken: String
    private let sessionStore: SessionStore
    private let sessionId: String
    private let onLoginExpired: () -> Void
    
    init(assistant: AssistantService, feedbackService: FeedbackService, accessToken: String, sessionStore: SessionStore, onLoginExpired: @escaping () -> Void) {
        self.assistant = assistant
        self.feedbackService = feedbackService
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
            if messages[answerPosition].text.isEmpty {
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
    
    
}
