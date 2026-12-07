import XCTest
@testable import LumaDomain

/// SCN-01 repeat detection.
///
/// The gate has no clock. A code is blocked until the frame-presence probe says
/// the frame is empty for a full run of probes; a quiet decode stream is never
/// treated as the code leaving.
final class ScanDeduplicatorTests: XCTestCase {
    func testARepeatedDetectionInTheSameViewActsOnce() {
        var gate = ScanDeduplicator()
        XCTAssertEqual(gate.record(["0123456789012"]), "0123456789012")
        for _ in 0..<20 {
            XCTAssertNil(gate.record(["0123456789012"]))
        }
        XCTAssertEqual(gate.blockedCodes, ["0123456789012"])
    }

    func testAFrameWithTwoCodesActsOnOneCodePerFrame() {
        var gate = ScanDeduplicator()
        XCTAssertEqual(gate.record(["111", "222"]), "111")
        XCTAssertEqual(gate.record(["111", "222"]), "222")
        XCTAssertNil(gate.record(["111", "222"]))
    }

    func testASilentDecodeGapIsNotTreatedAsTheCodeLeaving() {
        var gate = ScanDeduplicator()
        let codeA = "0089988662014"

        XCTAssertEqual(gate.record([codeA]), codeA)
        // The decoder goes quiet for any amount of time: no callbacks, no probes.
        // A held barcode must stay blocked when decoding resumes.
        XCTAssertNil(gate.record([codeA]))
        XCTAssertEqual(gate.blockedCodes, [codeA])
    }

    func testOneOrTwoEmptyProbesDoNotRearmAHeldCode() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        XCTAssertEqual(gate.record(["0089988662014"]), "0089988662014")

        gate.observeAbsence()
        gate.observeAbsence()
        XCTAssertNil(gate.record(["0089988662014"]), "two blurred or late probes are not proof the code left")

        // A decode in between resets the run entirely.
        gate.observeAbsence()
        XCTAssertNil(gate.record(["0089988662014"]))
        gate.observeAbsence()
        gate.observeAbsence()
        XCTAssertNil(gate.record(["0089988662014"]), "the streak restarted from the decode")
    }

    func testAFullAbsenceRunRearmsTheCodeForADeliberateReAim() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        let codeA = "0089988662014"

        XCTAssertEqual(gate.record([codeA]), codeA)
        gate.observeAbsence()
        gate.observeAbsence()
        XCTAssertEqual(gate.blockedCodes, [codeA])
        gate.observeAbsence()
        XCTAssertEqual(gate.blockedCodes, [])

        XCTAssertEqual(gate.record([codeA]), codeA, "after a real absence the same code may be scanned again")
        XCTAssertNil(gate.record([codeA]))
    }

    func testPresenceProbeWithVisibleCodesCancelsTheAbsenceRun() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        XCTAssertEqual(gate.record(["AAA"]), "AAA")

        gate.observeAbsence()
        gate.observeAbsence()
        gate.observePresence(["AAA"])
        gate.observeAbsence()
        gate.observeAbsence()
        XCTAssertEqual(gate.blockedCodes, ["AAA"], "a visible frame in the middle restarts the run")
        gate.observeAbsence()
        XCTAssertEqual(gate.blockedCodes, [])
    }

    func testClosingTheViewRearmsEveryCode() {
        var gate = ScanDeduplicator()
        XCTAssertEqual(gate.record(["0896123"]), "0896123")
        gate.reset()
        XCTAssertEqual(gate.blockedCodes, [])
        XCTAssertEqual(gate.record(["0896123"]), "0896123")
    }

    func testUnusableFramesAreIgnored() {
        var gate = ScanDeduplicator()
        XCTAssertNil(gate.record([]))
        XCTAssertNil(gate.record(["  "]))
        XCTAssertNil(gate.record(["012 345"]))
        XCTAssertEqual(gate.record(["012345"]), "012345")
    }

    func testTwoDifferentCodesEachActOnce() {
        var gate = ScanDeduplicator()
        XCTAssertEqual(gate.record(["012345"]), "012345")
        XCTAssertEqual(gate.record(["0896123"]), "0896123")
        XCTAssertNil(gate.record(["012345", "0896123"]))
    }

    func testLeadingZerosPreservedAndRapidDuplicatesIgnored() {
        var gate = ScanDeduplicator()
        XCTAssertEqual(gate.record(["  0012345  "]), "0012345")
        XCTAssertNil(gate.record(["0012345"]))
        XCTAssertNil(gate.record(["0012345\n"]))
        XCTAssertNil(gate.record(["0012345", "0012345"]))
    }

    func testHeldCodeAcrossABackgroundGapStaysBlockedOnResume() {
        var gate = ScanDeduplicator()
        let codeA = "0089988662014"

        XCTAssertEqual(gate.record([codeA]), codeA)
        // Background: the camera stops, so neither decodes nor probes arrive.
        // Resume: the same code is still under the lens.
        XCTAssertNil(gate.record([codeA]))
        XCTAssertEqual(gate.blockedCodes, [codeA])
    }

    func testBatch3SequenceAHoldBReAimAAndForeignCode() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        let codeA = "0089988662014"
        let codeB = "8998866200021"
        let foreign = "8990001122334"

        // 1. Scan A, then hold A in frame while decodes keep arriving.
        XCTAssertEqual(gate.record([codeA]), codeA)
        for _ in 0..<4 {
            XCTAssertNil(gate.record([codeA]))
            gate.observePresence([codeA])
        }

        // 2. Different code B scans immediately.
        XCTAssertEqual(gate.record([codeB]), codeB)
        XCTAssertNil(gate.record([codeB]))

        // 3. A leaves the frame: empty probes, then a deliberate re-aim. The
        // decode above is not an absence, so the run must restart from it.
        gate.observeAbsence()
        gate.observeAbsence()
        XCTAssertNil(gate.record([codeA]), "two probes are not a full absence run")
        gate.observeAbsence()
        gate.observeAbsence()
        gate.observeAbsence()
        XCTAssertEqual(gate.record([codeA]), codeA)
        XCTAssertNil(gate.record([codeA]))

        // 4. Foreign/unregistered code acts once; holding it does not spam lookups.
        XCTAssertEqual(gate.record([foreign]), foreign)
        XCTAssertNil(gate.record([foreign]))
    }

    func testDecodesDuringInFlightWorkKeepTheCodeBlockedWithoutConsumingANewCode() {
        var gate = ScanDeduplicator()
        XCTAssertEqual(gate.record(["AAA"]), "AAA")

        // While the catalog work for AAA is in flight, AAA stays in view and BBB
        // enters the frame. The flow forwards both as `noteVisible` only.
        gate.noteVisible(["AAA", "BBB"])
        gate.noteVisible(["AAA", "BBB"])

        XCTAssertEqual(gate.blockedCodes, ["AAA"])
        XCTAssertEqual(gate.record(["AAA", "BBB"]), "BBB")
        XCTAssertNil(gate.record(["AAA", "BBB"]))
    }
}
