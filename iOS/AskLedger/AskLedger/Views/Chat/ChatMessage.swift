import Foundation

struct ChatMessage: Identifiable, Equatable {
    enum Sender { case customer, assistant }
    enum Stage { case waiting, lookingUp, writing, complete }
    
    let id = UUID()
    let sender: Sender
    var text: String
    var stage: Stage = .complete
    var sourceArticles: [String] = []
}
