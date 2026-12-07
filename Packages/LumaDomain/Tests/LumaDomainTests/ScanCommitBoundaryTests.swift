import XCTest
@testable import LumaDomain

/// The D12 sale commit boundary.
///
/// The catalog read and the cart write are two different phases. A read that
/// finishes after the screen closed is cancelled with no write and no beep,
/// because nothing was accepted. Once the read found a sellable unit while the
/// session was still live, the write is accepted: it runs to completion even if
/// the screen closes during it, adds exactly one unit, and plays exactly one
/// beep. Only the banner is dropped when its session is gone.
@MainActor
final class ScanCommitBoundaryTests: XCTestCase {
    /// A sale read whose catalog lookup and cart write can each be paused, so a
    /// close or a navigation can be placed exactly between them.
    @MainActor
    private final class GatedSale {
        var cartCounts: [String: Int] = [:]
        var lookupCalls = 0
        var writeCalls = 0
        var readContinuation: CheckedContinuation<ScanReadResolution, Never>?
        var commitContinuation: CheckedContinuation<ScanSessionResolution, Never>?

        func read(_ code: String) async -> ScanReadResolution {
            lookupCalls += 1
            return await withCheckedContinuation {
                (continuation: CheckedContinuation<ScanReadResolution, Never>) in
                readContinuation = continuation
            }
        }

        /// What the live read resolves to: one unit that may be committed.
        func pendingCommit() -> ScanReadResolution {
            .commit(
                ScanCartCommit { [self] in
                    writeCalls += 1
                    return await withCheckedContinuation {
                        (continuation: CheckedContinuation<ScanSessionResolution, Never>) in
                        commitContinuation = continuation
                    }
                }
            )
        }

        /// What the paused cart write resolves to: one added unit, one beep.
        func finishCommit(code: String = "0089988662014") -> ScanSessionResolution {
            cartCounts[code, default: 0] += 1
            return ScanSessionResolution(
                outcome: .added(
                    name: "Mi Goreng",
                    quantityText: "1",
                    unitLabel: "bungkus",
                    cartQuantityText: "\(cartCounts[code] ?? 0)",
                    cartLineCount: cartCounts.count
                ),
                errorMessage: nil,
                triggersSuccessBeep: true
            )
        }
    }

    func testALookupThatEndsAfterTheScreenClosedAddsNothingAndBeepsNothing() async {
        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var beeps = 0
        controller.onSuccessBeep = { beeps += 1 }
        let sale = GatedSale()

        controller.handleDetection(
            ["0089988662014"],
            session: session,
            requiresCatalogWork: true
        ) { code, _ in
            await sale.read(code)
        }
        while sale.readContinuation == nil { await Task.yield() }
        XCTAssertEqual(sale.lookupCalls, 1)

        // The screen closes while the lookup is still running.
        controller.endSession()
        sale.readContinuation?.resume(returning: sale.pendingCommit())
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(sale.writeCalls, 0, "a cancelled detection must not write the cart")
        XCTAssertEqual(beeps, 0, "a cancelled detection must not beep")
        XCTAssertEqual(controller.successBeepCount, 0)
        XCTAssertEqual(controller.outcome, .idle, "a dead session keeps its clean state")
        XCTAssertFalse(controller.isCommitting)
    }

    func testAnAcceptedWriteFinishesExactlyOnceAfterTheScreenCloses() async {
        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var beeps = 0
        controller.onSuccessBeep = { beeps += 1 }
        let sale = GatedSale()

        controller.handleDetection(
            ["0089988662014"],
            session: session,
            requiresCatalogWork: true
        ) { code, _ in
            await sale.read(code)
        }
        while sale.readContinuation == nil { await Task.yield() }
        sale.readContinuation?.resume(returning: sale.pendingCommit())
        while !controller.isCommitting { await Task.yield() }
        XCTAssertTrue(controller.isWorking, "the commit holds the busy gate")

        // The screen closes while the cart write is running.
        controller.endSession()
        sale.commitContinuation?.resume(returning: sale.finishCommit())
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(sale.writeCalls, 1, "an accepted write runs exactly once")
        XCTAssertEqual(beeps, 1, "the accepted write still plays its one beep")
        XCTAssertEqual(controller.successBeepCount, 1)
        XCTAssertEqual(controller.outcome, .idle, "the banner belongs to a dead session")
        XCTAssertFalse(controller.isWorking)
        XCTAssertFalse(controller.isCommitting)
        await controller.waitForPendingCommit()
    }

    func testExplicitNavigationWaitsForAnInFlightCommit() async {
        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var beeps = 0
        controller.onSuccessBeep = { beeps += 1 }
        let sale = GatedSale()

        controller.handleDetection(
            ["0089988662014"],
            session: session,
            requiresCatalogWork: true
        ) { code, _ in
            await sale.read(code)
        }
        while sale.readContinuation == nil { await Task.yield() }
        sale.readContinuation?.resume(returning: sale.pendingCommit())
        while !controller.isCommitting { await Task.yield() }

        controller.endSession()
        var navigationFinished = false
        let navigation = Task { @MainActor in
            await controller.waitForPendingCommit()
            navigationFinished = true
        }
        await Task.yield()
        XCTAssertFalse(navigationFinished, "navigation must not happen while the write is running")

        sale.commitContinuation?.resume(returning: sale.finishCommit())
        await navigation.value
        XCTAssertTrue(navigationFinished)
        XCTAssertEqual(sale.writeCalls, 1)
        XCTAssertEqual(beeps, 1)
    }

    func testStopAndRestartDuringACommitKeepsItSingleAndDoesNotLeakIntoTheNextSession() async {
        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var beeps = 0
        controller.onSuccessBeep = { beeps += 1 }
        let sale = GatedSale()

        controller.handleDetection(
            ["0089988662014"],
            session: session,
            requiresCatalogWork: true
        ) { code, _ in
            await sale.read(code)
        }
        while sale.readContinuation == nil { await Task.yield() }
        sale.readContinuation?.resume(returning: sale.pendingCommit())
        while !controller.isCommitting { await Task.yield() }

        controller.endSession()
        let nextSession = controller.beginSession()
        sale.commitContinuation?.resume(returning: sale.finishCommit())
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(sale.writeCalls, 1)
        XCTAssertEqual(beeps, 1, "the restarted session does not swallow the accepted write's beep")
        XCTAssertEqual(controller.outcome, .idle, "the next session does not inherit the old banner")
        XCTAssertFalse(controller.isWorking)

        // A restarted session starts clean, so A can be scanned again deliberately.
        var restartedLookups = 0
        controller.handleDetection(["0089988662014"], session: nextSession, requiresCatalogWork: true) { _, _ in
            restartedLookups += 1
            return .settled(
                ScanSessionResolution(outcome: .unknown(code: "0089988662014"))
            )
        }
        while controller.isWorking { await Task.yield() }
        XCTAssertEqual(restartedLookups, 1)
    }

    func testADuplicateDetectionDuringTheCommitCannotWriteTwice() async {
        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var beeps = 0
        controller.onSuccessBeep = { beeps += 1 }
        let sale = GatedSale()

        controller.handleDetection(
            ["0089988662014"],
            session: session,
            requiresCatalogWork: true
        ) { code, _ in
            await sale.read(code)
        }
        while sale.readContinuation == nil { await Task.yield() }
        sale.readContinuation?.resume(returning: sale.pendingCommit())
        while !controller.isCommitting { await Task.yield() }

        // A barcode still under the lens keeps decoding while the write runs.
        for _ in 0..<3 {
            controller.handleDetection(
                ["0089988662014"],
                session: session,
                requiresCatalogWork: true
            ) { code, _ in
                XCTFail("a busy commit must not start another lookup")
                return .settled(ScanSessionResolution(outcome: .unknown(code: code)))
            }
        }
        sale.commitContinuation?.resume(returning: sale.finishCommit())
        while controller.isWorking { await Task.yield() }

        XCTAssertEqual(sale.writeCalls, 1)
        XCTAssertEqual(beeps, 1)
        XCTAssertEqual(controller.successBeepCount, 1)
    }

    func testAManualSubmissionFollowsTheSameCommitBoundary() async {
        let controller = ScanFlowController()
        var beeps = 0
        controller.onSuccessBeep = { beeps += 1 }
        let stale = GatedSale()

        controller.manualCode = "0089988662014"
        let submit = Task { @MainActor in
            await controller.submitManualCode(requiresCatalogWork: true) { code, _ in
                await stale.read(code)
            }
        }
        while stale.readContinuation == nil { await Task.yield() }

        controller.endSession()
        stale.readContinuation?.resume(returning: stale.pendingCommit())
        await submit.value
        XCTAssertEqual(stale.writeCalls, 0, "a manual read that ends after the screen closed writes nothing")
        XCTAssertEqual(beeps, 0)

        // A second session with a live manual submission commits once.
        controller.beginSession()
        let live = GatedSale()
        controller.manualCode = "0089988662014"
        let submit2 = Task { @MainActor in
            await controller.submitManualCode(requiresCatalogWork: true) { code, _ in
                await live.read(code)
            }
        }
        while live.readContinuation == nil { await Task.yield() }
        live.readContinuation?.resume(returning: live.pendingCommit())
        while !controller.isCommitting { await Task.yield() }
        live.commitContinuation?.resume(returning: live.finishCommit())
        await submit2.value

        XCTAssertEqual(live.writeCalls, 1)
        XCTAssertEqual(beeps, 1)
        XCTAssertEqual(controller.successBeepCount, 1)
    }

    func testPerCodeRearmSurvivesInTheController() async {
        let controller = ScanFlowController(absenceProbesToRearm: 3)
        guard let session = controller.session else { return XCTFail("no session") }
        var lookupCodes: [String] = []
        var probeSequence: UInt64 = 0

        func detect(_ codes: [String]) async {
            controller.handleDetection(codes, session: session, requiresCatalogWork: true) { code, _ in
                lookupCodes.append(code)
                return .settled(ScanSessionResolution(outcome: .unknown(code: code)))
            }
            while controller.isWorking { await Task.yield() }
        }

        await detect(["0089988662014"])
        await detect(["0089988662014", "8998866200021"])
        XCTAssertEqual(lookupCodes, ["0089988662014", "8998866200021"])

        // A leaves, B stays readable in every probe: only A may act again.
        for _ in 0..<3 {
            probeSequence += 1
            controller.observePresence(
                ScanFrameProbe(sequence: probeSequence, codes: ["8998866200021"]),
                session: session
            )
        }
        await detect(["0089988662014", "8998866200021"])
        XCTAssertEqual(lookupCodes, ["0089988662014", "8998866200021", "0089988662014"])
    }
}
