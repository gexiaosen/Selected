import XCTest
@testable import Selected

@MainActor
final class QuotePulseGateTests: XCTestCase {
    func testEntryRefreshDoesNotPulseBeforeGateIsArmed() {
        XCTAssertFalse(QuotePulseGate.shouldPulse(isEnabled: false, reduceMotion: false,
                                                 oldValue: 3580, newValue: 3585.77))
    }

    func testRealQuoteChangePulsesAfterGateIsArmed() {
        XCTAssertTrue(QuotePulseGate.shouldPulse(isEnabled: true, reduceMotion: false,
                                                oldValue: 3580, newValue: 3585.77))
    }

    func testPlaceholdersUnchangedValuesAndReduceMotionStaySilent() {
        XCTAssertFalse(QuotePulseGate.shouldPulse(isEnabled: true, reduceMotion: false,
                                                 oldValue: 0, newValue: 3585.77))
        XCTAssertFalse(QuotePulseGate.shouldPulse(isEnabled: true, reduceMotion: false,
                                                 oldValue: 3585.77, newValue: 3585.77))
        XCTAssertFalse(QuotePulseGate.shouldPulse(isEnabled: true, reduceMotion: true,
                                                 oldValue: 3580, newValue: 3585.77))
    }
}
