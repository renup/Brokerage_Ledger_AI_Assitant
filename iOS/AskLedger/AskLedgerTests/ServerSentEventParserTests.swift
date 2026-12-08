import Foundation
import Testing
@testable import AskLedger

// The parser turns the server's text lines into events. It remembers the last "event:" name and attaches it to the
// next "data:" line, so these tests feed it lines the way the server sends them.
// MainActor because the app's types are MainActor by default (a project setting).
@MainActor
struct ServerSentEventParserTests {

    @Test func eventLineAloneProducesNothing() {
        var parser = ServerSentEventParser()
        #expect(parser.feed(line: "event: token") == nil)
    }

    @Test func dataLineAfterEventLineCarriesTheEventName() throws {
        var parser = ServerSentEventParser()
        _ = parser.feed(line: "event: token")
        let event = parser.feed(line: #"data: {"text":"Hi"}"#)
        let sent = try #require(event)
        #expect(sent.name == "token")
        #expect(String(decoding: sent.data, as: UTF8.self).contains("Hi"))
    }

    @Test func eachDataLineUsesTheLatestEventName() throws {
        var parser = ServerSentEventParser()
        _ = parser.feed(line: "event: tool")
        _ = parser.feed(line: "data: {}")
        _ = parser.feed(line: "event: token")
        let event = parser.feed(line: #"data: {"text":"Hi"}"#)
        let second = try #require(event)
        #expect(second.name == "token")
    }

    // The server always sends the event line first, but if it did not, the name is empty and AnswerUpdate ignores it.
    @Test func dataLineWithNoEventLineHasAnEmptyName() throws {
        var parser = ServerSentEventParser()
        let event = parser.feed(line: "data: {}")
        let sent = try #require(event)
        #expect(sent.name == "")
    }

    // A blank line ends an event in the format, and a ":" line is a comment (keep-alive). Neither makes an event.
    @Test(arguments: ["", ": keepalive", "id: 7", "retry: 1000"])
    func otherLinesProduceNothing(line: String) {
        var parser = ServerSentEventParser()
        #expect(parser.feed(line: line) == nil)
    }
}
