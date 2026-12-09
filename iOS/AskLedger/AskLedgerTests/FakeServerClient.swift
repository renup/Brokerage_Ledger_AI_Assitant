import Foundation
@testable import AskLedger

// A stand-in for the network. It remembers every request a service sends, and answers with the data or error
// the test chose, so a test can check exactly what would have gone over the wire without any server.
// A class so the test can read sentRequests after the service has used it.
final class FakeServerClient: ServerClient {
    var reply: Result<Data, Error>
    private(set) var sentRequests: [URLRequest] = []
    
    init(reply: Result<Data, Error> = .success(Data()), sentRequests: [URLRequest] = []) {
        self.reply = reply
        self.sentRequests = sentRequests
    }
    
    func send(_ request: URLRequest) async throws -> Data {
        sentRequests.append(request)
        return try reply.get()
    }
    
    // Not used by these tests: an empty stream
    func streamLines(_ request: URLRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
    
    
}


