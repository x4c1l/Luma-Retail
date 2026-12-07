import XCTest
@testable import LumaDomain

/// SCN-01 repeat detection.
///
/// The gate has no clock. A code stays blocked until its own run of frame
/// presence probes could not see it; a quiet decode stream is never treated as
/// the code leaving, and another code in the frame neither keeps it blocked nor
/// re-arms it.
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

        gate.probe([])
        gate.probe([])
        XCTAssertNil(gate.record(["0089988662014"]), "two blurred or late probes are not proof the code left")

        // A decode in between resets the run entirely.
        gate.probe([])
        XCTAssertNil(gate.record(["0089988662014"]))
        gate.probe([])
        gate.probe([])
        XCTAssertNil(gate.record(["0089988662014"]), "the streak restarted from the decode")
    }

    func testAFullAbsenceRunRearmsTheCodeForADeliberateReAim() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        let codeA = "0089988662014"

        XCTAssertEqual(gate.record([codeA]), codeA)
        gate.probe([])
        gate.probe([])
        XCTAssertEqual(gate.blockedCodes, [codeA])
        gate.probe([])
        XCTAssertEqual(gate.blockedCodes, [])

        XCTAssertEqual(gate.record([codeA]), codeA, "after a real absence the same code may be scanned again")
        XCTAssertNil(gate.record([codeA]))
    }

    func testPresenceProbeWithVisibleCodesCancelsTheAbsenceRun() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        XCTAssertEqual(gate.record(["AAA"]), "AAA")

        gate.probe([])
        gate.probe([])
        gate.probe(["AAA"])
        gate.probe([])
        gate.probe([])
        XCTAssertEqual(gate.blockedCodes, ["AAA"], "a visible frame in the middle restarts the run")
        gate.probe([])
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
            gate.probe([codeA])
        }

        // 2. Different code B scans immediately.
        XCTAssertEqual(gate.record([codeB]), codeB)
        XCTAssertNil(gate.record([codeB]))

        // 3. A leaves the frame: empty probes, then a deliberate re-aim. The
        // decode above is not an absence, so the run must restart from it.
        gate.probe([])
        gate.probe([])
        XCTAssertNil(gate.record([codeA]), "two probes are not a full absence run")
        gate.probe([])
        gate.probe([])
        gate.probe([])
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

    // MARK: - Per-code re-arm

    func testAHeldCodeRearmsWhileAnotherCodeStaysInTheFrame() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        let codeA = "0089988662014"
        let codeB = "8998866200021"

        XCTAssertEqual(gate.record([codeA]), codeA)
        XCTAssertEqual(gate.record([codeA, codeB]), codeB)

        // A leaves the frame, B stays under the lens for every probe.
        for _ in 0..<3 {
            gate.probe([codeB])
        }
        XCTAssertTrue(
            gate.blockedCodes.contains(codeB),
            "B was visible in every probe, so it must stay blocked"
        )
        XCTAssertFalse(
            gate.blockedCodes.contains(codeA),
            "A had its own full absence run, so it re-arms even while B is still visible"
        )
        XCTAssertEqual(gate.record([codeB]), nil, "B never left: no second unit")
        XCTAssertEqual(gate.record([codeA]), codeA, "A may be scanned again after a real absence")
    }

    func testAVisibleCodeNeverRearmsEvenAfterAnotherCodeLeft() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        let codeA = "0089988662014"
        let codeB = "8998866200021"

        XCTAssertEqual(gate.record([codeA]), codeA)
        XCTAssertEqual(gate.record([codeB]), codeB)

        // A leaves; B stays readable in every probe.
        for _ in 0..<10 {
            gate.probe([codeB])
        }
        XCTAssertEqual(gate.blockedCodes, [codeB])
        XCTAssertEqual(
            gate.record([codeB, "123456"]),
            "123456",
            "B stays blocked while the new code acts once"
        )
        XCTAssertEqual(gate.blockedCodes, [codeB, "123456"])
    }

    func testAbsenceRunIsPerCodeSoAFlappingCodeRestartsAlone() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        let codeA = "0089988662014"
        let codeB = "8998866200021"

        XCTAssertEqual(gate.record([codeA]), codeA)
        XCTAssertEqual(gate.record([codeA, codeB]), codeB)

        gate.probe([codeB])
        gate.probe([codeB])
        // B flickers out of one probe: its own run survives, A keeps counting.
        gate.probe([])
        gate.probe([codeB])
        XCTAssertFalse(gate.blockedCodes.contains(codeA), "A needed three absent probes and got three")
        XCTAssertTrue(gate.blockedCodes.contains(codeB), "B's own run was restarted by the visible probe")
    }

    // MARK: - Probe ordering and unusable probes

    func testALateProbeResultOlderThanTheLastAppliedOneIsDropped() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        let codeA = "0089988662014"
        XCTAssertEqual(gate.record([codeA]), codeA)

        gate.observe(ScanFrameProbe(sequence: 10, codes: [codeA]))
        gate.observe(ScanFrameProbe(sequence: 11, codes: [codeA]))
        // A late result from an older frame arrives out of order.
        gate.observe(ScanFrameProbe(sequence: 9, codes: []))
        XCTAssertEqual(gate.blockedCodes, [codeA], "an out-of-order result is not absence evidence")

        gate.observe(ScanFrameProbe(sequence: 12, codes: []))
        gate.observe(ScanFrameProbe(sequence: 13, codes: []))
        XCTAssertEqual(gate.blockedCodes, [codeA], "two ordered absent probes are not a run yet")
        gate.observe(ScanFrameProbe(sequence: 14, codes: []))
        XCTAssertEqual(gate.blockedCodes, [])
    }

    func testDuplicateProbeSequenceIsIgnored() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 2)
        XCTAssertEqual(gate.record(["AAA"]), "AAA")

        gate.observe(ScanFrameProbe(sequence: 5, codes: []))
        gate.observe(ScanFrameProbe(sequence: 5, codes: []))
        XCTAssertEqual(gate.blockedCodes, ["AAA"], "the same frame is not counted twice")
        gate.observe(ScanFrameProbe(sequence: 6, codes: []))
        XCTAssertEqual(gate.blockedCodes, [])
    }

    func testAFrameWithAnUndecodableBarcodeIsNotEvidenceOfAbsence() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        XCTAssertEqual(gate.record(["AAA"]), "AAA")

        for _ in 0..<5 {
            gate.probe([], unreadable: true)
        }
        XCTAssertEqual(
            gate.blockedCodes,
            ["AAA"],
            "a frame that held an unreadable barcode cannot re-arm a held code"
        )

        gate.probe([], unreadable: true)
        gate.probe([])
        gate.probe([])
        XCTAssertEqual(gate.blockedCodes, ["AAA"])
        gate.probe([])
        XCTAssertEqual(gate.blockedCodes, [], "three clean absent probes still re-arm")
    }

    func testUnreadableFramesAreNotAbsenceForAnyCode() {
        var gate = ScanDeduplicator(absenceProbesToRearm: 3)
        XCTAssertEqual(gate.record(["AAA"]), "AAA")
        XCTAssertEqual(gate.record(["AAA", "BBB"]), "BBB")

        gate.probe([], unreadable: true)
        gate.probe([], unreadable: true)
        gate.probe([], unreadable: true)
        XCTAssertEqual(gate.blockedCodes, ["AAA", "BBB"], "unreadable frames are not absence for anyone")

        gate.probe(["BBB"])
        gate.probe([])
        gate.probe([])
        XCTAssertTrue(
            gate.blockedCodes.contains("BBB"),
            "BBB still needs its own full run before it can act again"
        )
        XCTAssertFalse(gate.blockedCodes.contains("AAA"), "AAA left the frame and re-armed")
    }
}

private extension ScanDeduplicator {
    /// One probe in capture order, built the way the camera builds it.
    mutating func probe(_ codes: [String], unreadable: Bool = false) {
        observe(
            ScanFrameProbe(
                sequence: lastProbeSequence + 1,
                codes: codes,
                hadUnreadableBarcode: unreadable
            )
        )
    }
}
