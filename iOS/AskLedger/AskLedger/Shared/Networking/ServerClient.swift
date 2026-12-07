import Foundation

protocol ServerClient {
    func send(_ request: URLRequest) async throws -> Data
    func streamLines(_ request: URLRequest) -> AsyncThrowingStream<String, Error>
}

struct URLSessionServerClient: ServerClient {
    var session: URLSession = .shared
    
    func send(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            try response.requireSuccessStatus()
            return data
        } catch let error as ServerError {
            throw error
        } catch {
            throw ServerError.notReachable
        }
    }
    
    func streamLines(_ request: URLRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    try response.requireSuccessStatus()
                    for try await line in bytes.lines {
                        continuation.yield(line)
                    }
                    continuation.finish()
                } catch let error as ServerError {
                    continuation.finish(throwing: error)
                } catch {
                    continuation.finish(throwing: ServerError.notReachable)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
