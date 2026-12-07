import XCTest
@testable import LumaDomain

final class ScanControlsTests: XCTestCase {
    func testZoomCyclePresetsAndWrapAround() {
        XCTAssertEqual(ScanZoomCycle.presets(maxZoomFactor: 5.0), [1.0, 1.5, 2.0])
        XCTAssertEqual(ScanZoomCycle.presets(maxZoomFactor: 1.8), [1.0, 1.5])
        XCTAssertEqual(ScanZoomCycle.presets(maxZoomFactor: 1.0), [1.0])

        XCTAssertEqual(ScanZoomCycle.nextZoom(after: 1.0, maxZoomFactor: 5.0), 1.5)
        XCTAssertEqual(ScanZoomCycle.nextZoom(after: 1.5, maxZoomFactor: 5.0), 2.0)
        XCTAssertEqual(ScanZoomCycle.nextZoom(after: 2.0, maxZoomFactor: 5.0), 1.0)
        XCTAssertEqual(ScanZoomCycle.nextZoom(after: 1.5, maxZoomFactor: 1.8), 1.0)

        XCTAssertEqual(ScanZoomCycle.label(for: 1.0), "1×")
        XCTAssertEqual(ScanZoomCycle.label(for: 1.5), "1.5×")
        XCTAssertEqual(ScanZoomCycle.label(for: 2.0), "2×")
    }

    func testConfirmationCopyIncludesCartQuantityAndLineCount() {
        let detail = ScanConfirmationCopy.addedDetail(
            productName: "Kopi Bubuk",
            addedQuantity: "1",
            unitLabel: "bungkus",
            cartQuantity: "3"
        )
        XCTAssertEqual(detail, "Kopi Bubuk +1 bungkus · Di keranjang: 3 bungkus")
        XCTAssertEqual(ScanConfirmationCopy.openCartTitle(distinctLineCount: 2), "Buka keranjang (2)")
        XCTAssertEqual(ScanConfirmationCopy.openCartTitle(distinctLineCount: 0), "Buka keranjang")
    }

    func testManualSubmissionEvaluationChecksBusyBeforeValidation() {
        XCTAssertEqual(
            ScanManualSubmission.evaluate(rawCode: "0012345", isWorking: true),
            .busy(message: ScanManualSubmission.busyMessage)
        )
        XCTAssertEqual(
            ScanManualSubmission.evaluate(rawCode: "  ", isWorking: true),
            .busy(message: ScanManualSubmission.busyMessage)
        )
        XCTAssertEqual(
            ScanManualSubmission.evaluate(rawCode: "12 34", isWorking: false),
            .invalid(message: ScanManualSubmission.invalidMessage)
        )
        XCTAssertEqual(
            ScanManualSubmission.evaluate(rawCode: "  0012345 ", isWorking: false),
            .submit(code: "0012345")
        )
    }

    @MainActor
    func testCameraResolvingDonePreservesInputAndOutcomeUntilExplicitRetry() async {
        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var requests: [(code: String, fromCamera: Bool)] = []
        var firstContinuation: CheckedContinuation<ScanReadResolution, Never>?
        var secondContinuation: CheckedContinuation<ScanReadResolution, Never>?
        let unknown = { code in
            ScanReadResolution.settled(
                ScanSessionResolution(outcome: .unknown(code: code), errorMessage: nil)
            )
        }

        // Seed a visible prior outcome so we also prove busy Done never overwrites it.
        await withCheckedContinuation { seedStarted in
            controller.manualCode = "0111"
            Task {
                await controller.submitManualCode(requiresCatalogWork: true) { code, fromCamera in
                    requests.append((code, fromCamera))
                    return unknown(code)
                }
                seedStarted.resume()
            }
        }
        XCTAssertEqual(controller.outcome, .unknown(code: "0111"))

        // Start a camera detection and pause mid-resolve.
        await withCheckedContinuation { enteredResolver in
            controller.handleDetection(["0896123456789"], session: session, requiresCatalogWork: true) { code, fromCamera in
                requests.append((code, fromCamera))
                return await withCheckedContinuation {
                    (continuation: CheckedContinuation<ScanReadResolution, Never>) in
                    firstContinuation = continuation
                    enteredResolver.resume()
                }
            }
        }

        XCTAssertTrue(controller.isWorking)
        XCTAssertEqual(requests.count, 2)

        // Cashier types a barcode and taps Done, then taps Gunakan kode while still resolving.
        controller.manualCode = "0098765"
        await controller.submitManualCode(requiresCatalogWork: true) { code, fromCamera in
            requests.append((code, fromCamera))
            return unknown(code)
        }
        await controller.submitManualCode(requiresCatalogWork: true) { code, fromCamera in
            requests.append((code, fromCamera))
            return unknown(code)
        }

        XCTAssertEqual(controller.manualCode, "0098765", "input must remain intact while camera is resolving")
        XCTAssertEqual(controller.waitMessage, ScanManualSubmission.busyMessage)
        XCTAssertEqual(controller.outcome, .unknown(code: "0111"), "busy submit must not overwrite prior outcome")
        XCTAssertEqual(requests.count, 2, "busy submits must not trigger or queue catalog work")

        // Finish the in-flight camera resolution.
        let cameraMatched = ScanSessionOutcome.matched(productID: UUID(), name: "Teh Botol")
        firstContinuation?.resume(
            returning: .settled(
                ScanSessionResolution(outcome: cameraMatched, errorMessage: nil)
            )
        )
        while controller.isWorking {
            await Task.yield()
        }

        XCTAssertFalse(controller.isWorking)
        XCTAssertNil(controller.waitMessage)
        XCTAssertEqual(controller.outcome, cameraMatched)
        XCTAssertEqual(controller.manualCode, "0098765", "completing camera work must leave typed code for explicit action")
        XCTAssertEqual(requests.count, 2, "must not auto-submit after camera finishes")

        // Explicit retry starts resolving once; a rapid duplicate tap/Done while resolving does not duplicate.
        let retryTask = Task {
            await controller.submitManualCode(requiresCatalogWork: true) { code, fromCamera in
                requests.append((code, fromCamera))
                return await withCheckedContinuation {
                    (continuation: CheckedContinuation<ScanReadResolution, Never>) in
                    secondContinuation = continuation
                }
            }
        }
        while secondContinuation == nil {
            await Task.yield()
        }

        XCTAssertTrue(controller.isWorking)
        XCTAssertEqual(controller.manualCode, "")
        XCTAssertEqual(requests.count, 3)

        // Rapid duplicate Done while the retry itself is still resolving must not clobber outcome with .invalid.
        await controller.submitManualCode(requiresCatalogWork: true) { code, fromCamera in
            requests.append((code, fromCamera))
            return unknown(code)
        }
        XCTAssertEqual(controller.waitMessage, ScanManualSubmission.busyMessage)
        XCTAssertEqual(controller.outcome, cameraMatched)
        XCTAssertEqual(requests.count, 3)

        let manualMatched = ScanSessionOutcome.matched(productID: UUID(), name: "Gula Pasir")
        secondContinuation?.resume(
            returning: .settled(
                ScanSessionResolution(outcome: manualMatched, errorMessage: nil)
            )
        )
        await retryTask.value

        XCTAssertFalse(controller.isWorking)
        XCTAssertNil(controller.waitMessage)
        XCTAssertEqual(controller.outcome, manualMatched)
        XCTAssertEqual(requests.map(\.code), ["0111", "0896123456789", "0098765"])
        XCTAssertEqual(requests.map(\.fromCamera), [false, true, false])
    }

    @MainActor
    func testCameraFailureClearsWaitMessageAndKeepsInputReadyForRetry() async {
        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var cameraContinuation: CheckedContinuation<ScanReadResolution, Never>?

        await withCheckedContinuation { entered in
            controller.handleDetection(["08960001"], session: session, requiresCatalogWork: true) { _, _ in
                await withCheckedContinuation {
                    (continuation: CheckedContinuation<ScanReadResolution, Never>) in
                    cameraContinuation = continuation
                    entered.resume()
                }
            }
        }

        controller.manualCode = "001122"
        await controller.submitManualCode(requiresCatalogWork: true) { _, _ in
            .settled(ScanSessionResolution(outcome: .unknown(code: "001122"), errorMessage: nil))
        }
        XCTAssertEqual(controller.waitMessage, ScanManualSubmission.busyMessage)

        cameraContinuation?.resume(
            returning: .settled(
                ScanSessionResolution(outcome: nil, errorMessage: "Kode gagal diperiksa.")
            )
        )
        while controller.isWorking {
            await Task.yield()
        }

        XCTAssertNil(controller.waitMessage)
        XCTAssertEqual(controller.errorMessage, "Kode gagal diperiksa.")
        XCTAssertEqual(controller.manualCode, "001122")

        controller.scanAgain()
        XCTAssertNil(controller.waitMessage)
        XCTAssertNil(controller.errorMessage)
        XCTAssertEqual(controller.outcome, .idle)
        XCTAssertEqual(controller.manualCode, "")
    }

    func testStitchConfirmationCopyAndCartBadge() {
        XCTAssertEqual(
            ScanConfirmationCopy.addedTitle(
                productName: "Mi Goreng",
                addedQuantity: "1",
                unitLabel: "bungkus"
            ),
            "Mi Goreng (+1 bungkus)"
        )
        XCTAssertEqual(
            ScanConfirmationCopy.addedSubtitle(
                unitPrice: Money(rupiah: 3_500),
                cartQuantity: "2",
                unitLabel: "bungkus"
            ),
            "Rp3.500 · Di keranjang 2 bungkus"
        )
        XCTAssertEqual(ScanConfirmationCopy.cartItemBadge(distinctLineCount: 0), "0 item")
        XCTAssertEqual(ScanConfirmationCopy.cartItemBadge(distinctLineCount: 2), "2 item")
    }

    func testScannerBeepWaveformProducesValidClickFreeMonoPCMWAV() {
        let wav = ScannerBeepWaveform.makeWAVData(
            frequencyHz: 2_500,
            durationSeconds: 0.08,
            sampleRate: 44_100,
            amplitude: 0.55
        )
        let expectedSamples = 3_528
        XCTAssertEqual(wav.count, 44 + expectedSamples * 2)
        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: wav[12..<16], as: UTF8.self), "fmt ")
        XCTAssertEqual(String(decoding: wav[36..<40], as: UTF8.self), "data")

        func readInt16LE(sampleIndex: Int) -> Int16 {
            let offset = 44 + sampleIndex * 2
            let lo = UInt16(wav[offset])
            let hi = UInt16(wav[offset + 1]) << 8
            return Int16(bitPattern: lo | hi)
        }

        XCTAssertEqual(readInt16LE(sampleIndex: 0), 0, "attack ramp must start at zero to avoid speaker click")
        XCTAssertEqual(
            readInt16LE(sampleIndex: expectedSamples - 1),
            0,
            "decay ramp must end at zero to avoid speaker click"
        )

        var maxMagnitude: Int32 = 0
        for index in 0..<expectedSamples {
            let value = abs(Int32(readInt16LE(sampleIndex: index)))
            if value > maxMagnitude {
                maxMagnitude = value
            }
        }
        XCTAssertGreaterThan(maxMagnitude, 12_000, "scanner tone must carry audible non-zero PCM amplitude")
    }

    @MainActor
    func testSuccessBeepFiresStrictlyOnSaleAdditionAndNeverOnHoldUnknownArchivedFailureLookupOrCapture() async {
        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var beepCallbacks = 0
        controller.onSuccessBeep = {
            beepCallbacks += 1
        }

        let codeA = "0089988662014"
        let codeB = "8998866200021"
        let codeUnknown = "8990001122334"
        let codeArchived = "8990007777777"
        let codeInvalidUnit = "8990008888888"
        var cartCounts: [String: Int] = [:]

        // The sale resolver mirrors the app: the read never writes, the commit
        // closure performs the one cart write and reports the added unit.
        let saleResolver: @MainActor (String, Bool) async -> ScanReadResolution = { code, _ in
            switch code {
            case codeA:
                return .commit(
                    ScanCartCommit {
                        let next = (cartCounts[codeA] ?? 0) + 1
                        cartCounts[codeA] = next
                        return ScanSessionResolution(
                            outcome: .added(
                                name: "Mi Goreng",
                                quantityText: "1",
                                unitLabel: "bungkus",
                                cartQuantityText: "\(next)",
                                cartLineCount: cartCounts.count
                            ),
                            errorMessage: nil,
                            triggersSuccessBeep: true
                        )
                    }
                )
            case codeB:
                return .commit(
                    ScanCartCommit {
                        let next = (cartCounts[codeB] ?? 0) + 1
                        cartCounts[codeB] = next
                        return ScanSessionResolution(
                            outcome: .added(
                                name: "Teh Botol",
                                quantityText: "1",
                                unitLabel: "botol",
                                cartQuantityText: "\(next)",
                                cartLineCount: cartCounts.count
                            ),
                            errorMessage: nil,
                            triggersSuccessBeep: true
                        )
                    }
                )
            case codeArchived:
                return .settled(
                    ScanSessionResolution(
                        outcome: .archived(name: "Kopi Lama"),
                        errorMessage: nil,
                        triggersSuccessBeep: false
                    )
                )
            case codeInvalidUnit:
                return .settled(
                    ScanSessionResolution(
                        outcome: .invalid(message: "Satuan Dus diarsipkan atau tidak punya harga, jadi tidak bisa dijual."),
                        errorMessage: "Satuan Dus diarsipkan atau tidak punya harga, jadi tidak bisa dijual.",
                        triggersSuccessBeep: false
                    )
                )
            default:
                return .settled(
                    ScanSessionResolution(
                        outcome: .unknown(code: code),
                        errorMessage: nil,
                        triggersSuccessBeep: false
                    )
                )
            }
        }

        func drainWork() async {
            await Task.yield()
            while controller.isWorking {
                await Task.yield()
            }
        }

        // Probe frames in capture order, the way the camera stamps them.
        var probeSequence: UInt64 = 0
        func nextProbe(_ codes: [String]) -> ScanFrameProbe {
            probeSequence += 1
            return ScanFrameProbe(sequence: probeSequence, codes: codes)
        }

        // 1. Scan A -> +1, beep 1.
        controller.handleDetection([codeA], session: session, requiresCatalogWork: true, resolver: saleResolver)
        await drainWork()
        XCTAssertEqual(cartCounts[codeA], 1)
        XCTAssertEqual(beepCallbacks, 1)
        XCTAssertEqual(controller.successBeepCount, 1)

        // 2. Hold A in frame across a long, silent decode gap -> 0 extra units, 0 extra beeps.
        for _ in 0..<3 {
            controller.handleDetection([codeA], session: session, requiresCatalogWork: true, resolver: saleResolver)
            await drainWork()
        }
        XCTAssertEqual(cartCounts[codeA], 1)
        XCTAssertEqual(beepCallbacks, 1)

        // 2b. Two blurred/late probes are not proof that A left the frame.
        controller.observePresence(nextProbe([]), session: session)
        controller.observePresence(nextProbe([]), session: session)
        controller.handleDetection([codeA], session: session, requiresCatalogWork: true, resolver: saleResolver)
        await drainWork()
        XCTAssertEqual(cartCounts[codeA], 1, "a short absence run must not add a unit")
        XCTAssertEqual(beepCallbacks, 1)

        // 3. Scan B -> +1 immediately, beep 2.
        controller.handleDetection([codeB], session: session, requiresCatalogWork: true, resolver: saleResolver)
        await drainWork()
        XCTAssertEqual(cartCounts[codeB], 1)
        XCTAssertEqual(beepCallbacks, 2)

        // 4. Deliberately re-aim A after the presence probe saw an empty frame
        //    for a full run -> A becomes 2, beep 3. The run restarts because the
        //    decode above cleared it.
        controller.observePresence(nextProbe([]), session: session)
        controller.observePresence(nextProbe([]), session: session)
        controller.observePresence(nextProbe([]), session: session)
        controller.handleDetection([codeA], session: session, requiresCatalogWork: true, resolver: saleResolver)
        await drainWork()
        XCTAssertEqual(cartCounts[codeA], 2)
        XCTAssertEqual(cartCounts[codeB], 1)
        XCTAssertEqual(beepCallbacks, 3)

        // 5. Unknown, archived, invalid unit, lookup, and capture must NEVER trigger a success beep.
        controller.handleDetection([codeUnknown], session: session, requiresCatalogWork: true, resolver: saleResolver)
        await drainWork()
        XCTAssertEqual(controller.outcome, .unknown(code: codeUnknown))
        XCTAssertEqual(beepCallbacks, 3)

        controller.handleDetection([codeArchived], session: session, requiresCatalogWork: true, resolver: saleResolver)
        await drainWork()
        XCTAssertEqual(controller.outcome, .archived(name: "Kopi Lama"))
        XCTAssertEqual(beepCallbacks, 3)

        controller.handleDetection([codeInvalidUnit], session: session, requiresCatalogWork: true, resolver: saleResolver)
        await drainWork()
        XCTAssertEqual(beepCallbacks, 3)

        controller.handleDetection(["8991111"], session: session, requiresCatalogWork: true) { _, _ in
            .settled(
                ScanSessionResolution(
                    outcome: .matched(productID: UUID(), name: "Mi Goreng"),
                    errorMessage: nil,
                    triggersSuccessBeep: false
                )
            )
        }
        await drainWork()
        XCTAssertEqual(beepCallbacks, 3)

        controller.handleDetection(["8992222"], session: session, requiresCatalogWork: false) { code, _ in
            .settled(
                ScanSessionResolution(
                    outcome: .captured(code: code),
                    errorMessage: nil,
                    triggersSuccessBeep: false
                )
            )
        }
        await drainWork()
        XCTAssertEqual(beepCallbacks, 3)

        controller.clearAfterUndo()
        XCTAssertEqual(controller.outcome, .idle)
        XCTAssertEqual(beepCallbacks, 3)
    }
}
