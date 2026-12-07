import Foundation

protocol HealthCheckService {
    func isServerReachable() async -> Bool
}

struct LedgerHealthCheckService: HealthCheckService {
    let baseAddress: URL
    
    func isServerReachable() async -> Bool {
        guard let url = URL(string: "health", relativeTo: baseAddress) else {
            return false
        }
        
        do {
            _ = try await URLSession.shared.data(from: url)
            return true
        } catch {
            return false
        }
    }
}
