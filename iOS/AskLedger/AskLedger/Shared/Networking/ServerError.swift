import Foundation

enum ServerError: Error, Equatable {
    case notReachable
    case unauthorized
    case unexpectedStatus(Int)
    case unreadableReply
}

extension URLResponse {
    func requireSuccessStatus() throws {
        let status = (self as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw ServerError.unauthorized }
        guard status == 200 else { throw ServerError.unexpectedStatus(status) }
    }
}

extension Data {
    func decoded<Reply: Decodable>(as type: Reply.Type) throws -> Reply {
        do {
            return try JSONDecoder().decode(type, from: self)
        } catch {
            throw ServerError.unreadableReply
        }
    }
}
