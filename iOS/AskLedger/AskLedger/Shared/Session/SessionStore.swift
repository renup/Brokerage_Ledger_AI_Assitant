import Foundation

protocol SessionStore {
    func savedSessionId() -> String?
    func save(sessionId: String)
    func clear()
}

struct UserDefaultsSessionStore: SessionStore {
    private let key = "conversationSessionId"
    var defaults: UserDefaults = .standard
    
    func savedSessionId() -> String? {
        defaults.string(forKey: key)
    }
    
    func save(sessionId: String) {
        defaults.set(sessionId, forKey: key)
    }
    
    func clear() {
        defaults.removeObject(forKey: key)
    }
}
