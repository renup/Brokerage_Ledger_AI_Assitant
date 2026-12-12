import Testing
@testable import AskLedger

// Tests the short duration text shown beside each step and turn.
struct DurationTextTests {
    @Test func underASecondIsShownInMilliseconds() {
        #expect(DurationText.shortText(milliseconds: 0) == "0 ms")
        #expect(DurationText.shortText(milliseconds: 13) == "13 ms")
        #expect(DurationText.shortText(milliseconds: 999) == "999 ms")
    }
    
    @Test func aSecondOrMoreIsShownInSecondsWithOneDecimal() {
        #expect(DurationText.shortText(milliseconds: 1000) == "1.0 s")
        #expect(DurationText.shortText(milliseconds: 9454) == "9.5 s")
        #expect(DurationText.shortText(milliseconds: 12_000) == "12.0 s")
    }
}
