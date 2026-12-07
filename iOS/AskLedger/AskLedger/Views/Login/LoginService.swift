import Foundation

protocol LoginService {
    func logIn(email: String, password: String) async throws -> String
}

struct LedgerLoginService: LoginService {
    let baseAddress: URL
    let client: ServerClient
    
    private struct LoginBody: Encodable {
        let email: String
        let password: String
    }
    
    private struct LoginReply: Decodable {
        let accessToken: String
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
        }
    }
    
    func logIn(email: String, password: String) async throws -> String {
        let request = try URLRequest.jsonPost(to: baseAddress.appending(path: "auth/login"), body: LoginBody(email: email, password: password))
        return try await client.send(request).decoded(as: LoginReply.self).accessToken
    }
}
