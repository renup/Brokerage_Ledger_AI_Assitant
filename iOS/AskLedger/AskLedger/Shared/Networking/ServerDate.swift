import Foundation

// The server writes times like "2026-12-11T00:32:12.007228Z". The default JSON decoder cannot read the
// fractions of a second, so every screen that shows a server time reads it through here.
// Returns nil for text that is not a time.
enum ServerDate {
    static func parse(_ text: String) -> Date? {
        let reader = ISO8601DateFormatter()
        reader.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return reader.date(from: text)
    }
}
