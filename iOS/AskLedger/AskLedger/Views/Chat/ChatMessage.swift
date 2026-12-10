import Foundation

struct ChatMessage: Identifiable, Equatable {
    enum Sender { case customer, assistant }
    enum Stage { case waiting, lookingUp, writing, complete }
    
    let id = UUID()
    let sender: Sender
    var text: String
    var stage: Stage = .complete
    var sourceArticles: [String] = []
    // The server's id for this reply: needed to rate it. Nil until the reply is saved (and for the customer's own messages).
    var serverId: String? = nil
    // The customer's thumb on this answer, nil if none yet
    var rating: AnswerRating? = nil
    // Changes the assistant proposed in this answer, shown as cards under it. Usually none; a message can hold several.
    var proposals: [Proposal] = []
}
