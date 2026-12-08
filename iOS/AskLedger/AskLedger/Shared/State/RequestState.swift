import Foundation

// Where one server request stands. Every screen that calls the server uses this one enum.
enum RequestState: Equatable {
    // Nothing has been asked yet (or the screen was reset). Not a result.
    case idle
    case inProgress
    // The last request finished well
    case succeeded
    case failed(message: String)
    
    var isInProgress: Bool { self == .inProgress }
}
