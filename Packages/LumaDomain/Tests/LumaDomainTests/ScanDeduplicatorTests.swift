import XCTest
@testable import LumaDomain

/// SCN-01 repeat detection. Time is supplied by the test, so the cooldown is a
/// pure rule with no wall clock.
final class ScanDeduplicatorTests: XCTestCase {
    func testARepeatedDetectionInTheSameViewActsOnce() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        XCTAssertEqual(gate.record(["0123456789012"], at: 0), "0123456789012")
        for elapsed in stride(from: 0.2, through: 5.0, by: 0.2) {
            XCTAssertNil(gate.record(["0123456789012"], at: elapsed))
        }
        XCTAssertEqual(gate.blockedCodes, ["0123456789012"])
    }

    func testAFrameWithTwoCodesActsOnOneCodePerFrame() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        XCTAssertEqual(gate.record(["111", "222"], at: 0), "111")
        XCTAssertEqual(gate.record(["111", "222"], at: 0.1), "222")
        XCTAssertNil(gate.record(["111", "222"], at: 0.2))
    }

    func testTheCodeIsArmedAgainAfterItLeavesTheFrame() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        XCTAssertEqual(gate.record(["0123456789012"], at: 0), "0123456789012")
        XCTAssertNil(gate.record([], at: 1.0), "1 s away is not long enough")
        XCTAssertNil(gate.record(["0123456789012"], at: 1.5), "back too soon")
        XCTAssertNil(gate.record([], at: 2.0))
        XCTAssertNil(gate.record([], at: 3.5), "release happens inside record, not on the empty frame")
        XCTAssertEqual(
            gate.record(["0123456789012"], at: 3.6),
            "0123456789012",
            "after the absence window the same code may be scanned again"
        )
    }

    func testClosingTheViewRearmsEveryCode() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        XCTAssertEqual(gate.record(["0896123"], at: 0), "0896123")
        gate.reset()
        XCTAssertEqual(gate.blockedCodes, [])
        XCTAssertEqual(gate.record(["0896123"], at: 0.1), "0896123")
    }

    func testUnusableFramesAreIgnored() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        XCTAssertNil(gate.record([], at: 0))
        XCTAssertNil(gate.record(["  "], at: 0.1))
        XCTAssertNil(gate.record(["012 345"], at: 0.2))
        XCTAssertEqual(gate.record(["012345"], at: 0.3), "012345")
    }

    func testTwoDifferentCodesEachActOnce() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        XCTAssertEqual(gate.record(["012345"], at: 0), "012345")
        XCTAssertEqual(gate.record(["0896123"], at: 0.5), "0896123")
        XCTAssertNil(gate.record(["012345", "0896123"], at: 1.0))
    }

    func testLeadingZerosPreservedAndRapidDuplicatesIgnored() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        XCTAssertEqual(gate.record(["  0012345  "], at: 0.0), "0012345")
        XCTAssertNil(gate.record(["0012345"], at: 0.05))
        XCTAssertNil(gate.record(["0012345\n"], at: 0.10))
        XCTAssertNil(gate.record(["0012345", "0012345"], at: 0.15))
    }
}
