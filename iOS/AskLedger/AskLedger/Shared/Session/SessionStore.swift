import Foundation

// Remembers the id of the conversation between app launches, so the app can ask the server for its earlier messages.
// A protocol so tests and previews can use an in-memory fake instead of the phone's saved data.
protocol SessionStore {
    func savedSessionId() -> String?
    func save(sessionId: String)
    func clear()
}

// The real store: the phone's UserDefaults (small settings saved on the device)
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
