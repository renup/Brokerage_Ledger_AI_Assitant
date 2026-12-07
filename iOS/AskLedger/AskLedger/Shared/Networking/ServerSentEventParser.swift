import Foundation

struct ServerSentEvent {
    let name: String
    let data: Data
}

struct ServerSentEventParser {
    private var eventName = ""

    mutating func feed(line: String) -> ServerSentEvent? {
        if line.hasPrefix("data:") {
            return ServerSentEvent(name: eventName, data: Data(line.dropFirst("data:".count).utf8))
        }
        if line.hasPrefix("event:") {
            eventName = line.dropFirst("event:".count).trimmingCharacters(in: .whitespaces)
            return nil
        }
        return nil
    }
}
