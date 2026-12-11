import Foundation

enum ServerAddresses {
    private static let developmentMac = "Renus-MacBook-Pro.local"

    static let ledgerCore = URL(string: "http://\(developmentMac):8000")!
    static let assistant = URL(string: "http://\(developmentMac):8001")!
}
