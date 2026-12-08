import Foundation

enum RequestState: Equatable {
    case idle
    case inProgress
    case failed(message: String)
    
    var isInProgress: Bool { self == .inProgress }
}
