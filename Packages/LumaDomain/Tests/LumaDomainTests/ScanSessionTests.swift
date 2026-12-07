import XCTest
@testable import LumaDomain

/// Session tokens are the guard against a camera callback, a `start()` result,
/// or a lookup that arrives after the scan screen moved on.
final class ScanSessionTests: XCTestCase {
    func testOpenInvalidatesEveryPreviouslyIssuedToken() {
        var registry = ScanSessionRegistry()
        let first = registry.open()
        let second = registry.open()

        XCTAssertFalse(registry.isCurrent(first))
        XCTAssertTrue(registry.isCurrent(second))
        XCTAssertNotEqual(first, second)
    }

    func testCloseInvalidatesTheCurrentToken() {
        var registry = ScanSessionRegistry()
        let token = registry.open()
        XCTAssertTrue(registry.isCurrent(token))

        registry.close()
        XCTAssertNil(registry.current)
        XCTAssertFalse(registry.isCurrent(token))

        let next = registry.open()
        XCTAssertNotEqual(next, token)
        XCTAssertTrue(registry.isCurrent(next))
    }

    func testClosingTwiceIsIdempotentAndNeverReusesAToken() {
        var registry = ScanSessionRegistry()
        let first = registry.open()
        registry.close()
        registry.close()
        XCTAssertNil(registry.current)

        let next = registry.open()
        XCTAssertNotEqual(next, first)
        XCTAssertTrue(registry.isCurrent(next))
    }

    @MainActor
    func testFlowControllerDropsCameraCallbacksFromEndedSession() async {
        let controller = ScanFlowController()
        guard let endedSession = controller.session else {
            return XCTFail("a new flow controller starts with a session")
        }
        let current = controller.beginSession()
        XCTAssertNotEqual(endedSession, current)

        var resolved: [String] = []
        controller.handleDetection(["AAA"], session: endedSession, requiresCatalogWork: true) { code, _ in
            resolved.append(code)
            return .settled(ScanSessionResolution())
        }
        await Task.yield()
        XCTAssertTrue(resolved.isEmpty, "a callback after endSession must not act")
        XCTAssertNil(controller.lastDetectedCode)
        XCTAssertFalse(controller.isWorking)

        controller.handleDetection(["BBB"], session: current, requiresCatalogWork: false) { code, _ in
            resolved.append(code)
            return .settled(ScanSessionResolution(outcome: .captured(code: code)))
        }
        await Task.yield()
        XCTAssertEqual(resolved, ["BBB"])
    }

    @MainActor
    func testFlowControllerDropsAResultThatArrivesAfterEndSession() async {
        let controller = ScanFlowController()
        guard let session = controller.session else {
            return XCTFail("a new flow controller starts with a session")
        }
        var beeps = 0
        controller.onSuccessBeep = { beeps += 1 }
        var pending: CheckedContinuation<ScanReadResolution, Never>?

        await withCheckedContinuation { (entered: CheckedContinuation<Void, Never>) in
            controller.handleDetection(["0089988662014"], session: session, requiresCatalogWork: true) { _, _ in
                await withCheckedContinuation { (resume: CheckedContinuation<ScanReadResolution, Never>) in
                    pending = resume
                    entered.resume()
                }
            }
        }
        XCTAssertTrue(controller.isWorking, "the lookup is still in flight")

        // The screen closes (or Lihat keranjang / Tambah produk is tapped) while
        // the lookup is still running.
        controller.endSession()
        XCTAssertFalse(controller.isWorking)

        pending?.resume(
            returning: .settled(
                ScanSessionResolution(
                    outcome: .unknown(code: "0089988662014"),
                    errorMessage: nil,
                    triggersSuccessBeep: false
                )
            )
        )
        for _ in 0..<5 {
            await Task.yield()
        }

        XCTAssertEqual(controller.outcome, .idle, "a dead session must not show a banner")
        XCTAssertEqual(controller.successBeepCount, 0)
        XCTAssertEqual(beeps, 0, "a dead session must not beep")
        XCTAssertNil(controller.lastDetectedCode)
    }

    @MainActor
    func testPresenceFromAStaleSessionCannotRearmTheCurrentOne() async {
        let controller = ScanFlowController(absenceProbesToRearm: 1)
        guard let stale = controller.session else {
            return XCTFail("a new flow controller starts with a session")
        }
        let current = controller.beginSession()

        var resolved: [String] = []
        func detect(_ codes: [String], _ session: ScanSessionToken) async {
            controller.handleDetection(codes, session: session, requiresCatalogWork: false) { code, _ in
                resolved.append(code)
                return .settled(
                    ScanSessionResolution(
                        outcome: .captured(code: code),
                        errorMessage: nil,
                        triggersSuccessBeep: false
                    )
                )
            }
            await Task.yield()
        }

        await detect(["AAA"], current)
        XCTAssertEqual(resolved, ["AAA"])

        controller.observePresence(ScanFrameProbe(sequence: 1, codes: []), session: stale)
        await detect(["AAA"], current)
        XCTAssertEqual(
            resolved,
            ["AAA"],
            "an empty probe from the old camera session must not rearm a held code"
        )

        controller.observePresence(ScanFrameProbe(sequence: 1, codes: []), session: current)
        await detect(["AAA"], current)
        XCTAssertEqual(resolved, ["AAA", "AAA"], "an absence probe from the live session rearms the code")
    }
}
