import Foundation

// One turn with all its steps (GET /traces/{id}). The turn's own fields sit beside "steps" in the same JSON object.
struct TurnDetail: Decodable, Equatable {
    let turn: RecentTurn
    let steps: [TurnStep]
    let answer: String?
    
    enum CodingKeys: String, CodingKey {
        case steps, answer
    }
    
    init(from decoder: any Decoder) throws {
        self.turn = try RecentTurn(from: decoder)
        self.steps = try decoder.container(keyedBy: CodingKeys.self).decode([TurnStep].self, forKey: .steps)
        self.answer = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .answer)
    }
}
