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

    func testReAimAfterAbsenceWithoutEmptyFramesRearmsOnRealAVFoundationStream() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        let codeA = "0089988662014"

        XCTAssertEqual(gate.record([codeA], at: 0.0), codeA)
        XCTAssertNil(gate.record([codeA], at: 0.2))
        XCTAssertNil(gate.record([codeA], at: 0.5))
        // Returning before 2.0 s out of view is still ignored and refreshes sighting.
        XCTAssertNil(gate.record([codeA], at: 1.9))
        // Real AVCaptureMetadataOutput emits zero callbacks while no barcode is in view.
        // Re-entering view >= 2.0 s after 1.9 s must re-arm and act once.
        XCTAssertEqual(gate.record([codeA], at: 3.95), codeA)
        XCTAssertNil(gate.record([codeA], at: 4.10))
    }

    func testBatch3SequenceAHoldBReAimAAndForeignCode() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        let codeA = "0089988662014"
        let codeB = "8998866200021"
        let foreign = "8990001122334"

        // 1. Scan A, then hold A in frame.
        XCTAssertEqual(gate.record([codeA], at: 0.0), codeA)
        for heldAt in [0.2, 0.4, 0.7, 1.0] {
            XCTAssertNil(gate.record([codeA], at: heldAt))
        }

        // 2. Different code B scans immediately without waiting for A's cooldown.
        XCTAssertEqual(gate.record([codeB], at: 1.15), codeB)
        XCTAssertNil(gate.record([codeB], at: 1.30))

        // 3. Deliberately re-aim A after A has been out of frame >= 2.0 s (since t = 1.0).
        XCTAssertEqual(gate.record([codeA], at: 3.05), codeA)
        XCTAssertNil(gate.record([codeA], at: 3.20))

        // 4. Scan foreign/unregistered code once; holding it does not spam lookups.
        XCTAssertEqual(gate.record([foreign], at: 3.45), foreign)
        XCTAssertNil(gate.record([foreign], at: 3.65))
    }

    func testRefreshVisibleDuringInFlightWorkKeepsHeldCodeBlockedWithoutConsumingNewCode() {
        var gate = ScanDeduplicator(absenceWindow: 2)
        XCTAssertEqual(gate.record(["AAA"], at: 0.0), "AAA")

        // While catalog work is in flight across t = 0.8..2.1, AAA remains held in view
        // and BBB enters the frame.
        gate.refreshVisible(["AAA", "BBB"], at: 0.8)
        gate.refreshVisible(["AAA", "BBB"], at: 1.5)
        gate.refreshVisible(["AAA", "BBB"], at: 2.1)

        XCTAssertEqual(gate.blockedCodes, ["AAA"])
        // Once idle at t = 2.2, AAA must still be blocked (it never left view) while BBB acts.
        XCTAssertEqual(gate.record(["AAA", "BBB"], at: 2.2), "BBB")
        XCTAssertNil(gate.record(["AAA", "BBB"], at: 2.3))
    }
}
