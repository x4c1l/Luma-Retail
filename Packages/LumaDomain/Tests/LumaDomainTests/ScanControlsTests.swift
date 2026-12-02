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
        let controller = ScanFlowController(cooldown: 2)
        var requests: [(code: String, fromCamera: Bool)] = []
        var firstContinuation: CheckedContinuation<ScanSessionResolution, Never>?
        var secondContinuation: CheckedContinuation<ScanSessionResolution, Never>?

        // Seed a visible prior outcome so we also prove busy Done never overwrites it.
        await withCheckedContinuation { seedStarted in
            controller.manualCode = "0111"
            Task {
                await controller.submitManualCode(requiresCatalogWork: true) { code, fromCamera in
                    requests.append((code, fromCamera))
                    return ScanSessionResolution(outcome: .unknown(code: code), errorMessage: nil)
                }
                seedStarted.resume()
            }
        }
        XCTAssertEqual(controller.outcome, .unknown(code: "0111"))

        // Start a camera detection and pause mid-resolve.
        await withCheckedContinuation { enteredResolver in
            controller.handleDetection(["0896123456789"], requiresCatalogWork: true) { code, fromCamera in
                requests.append((code, fromCamera))
                return await withCheckedContinuation { continuation in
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
            return ScanSessionResolution(outcome: .unknown(code: code), errorMessage: nil)
        }
        await controller.submitManualCode(requiresCatalogWork: true) { code, fromCamera in
            requests.append((code, fromCamera))
            return ScanSessionResolution(outcome: .unknown(code: code), errorMessage: nil)
        }

        XCTAssertEqual(controller.manualCode, "0098765", "input must remain intact while camera is resolving")
        XCTAssertEqual(controller.waitMessage, ScanManualSubmission.busyMessage)
        XCTAssertEqual(controller.outcome, .unknown(code: "0111"), "busy submit must not overwrite prior outcome")
        XCTAssertEqual(requests.count, 2, "busy submits must not trigger or queue catalog work")

        // Finish the in-flight camera resolution.
        let cameraAdded = ScanSessionOutcome.added(
            name: "Teh Botol",
            quantityText: "1",
            unitLabel: "botol",
            cartQuantityText: "1",
            cartLineCount: 1
        )
        firstContinuation?.resume(returning: ScanSessionResolution(outcome: cameraAdded, errorMessage: nil))
        while controller.isWorking {
            await Task.yield()
        }

        XCTAssertFalse(controller.isWorking)
        XCTAssertNil(controller.waitMessage)
        XCTAssertEqual(controller.outcome, cameraAdded)
        XCTAssertEqual(controller.manualCode, "0098765", "completing camera work must leave typed code for explicit action")
        XCTAssertEqual(requests.count, 2, "must not auto-submit after camera finishes")

        // Explicit retry starts resolving once; a rapid duplicate tap/Done while resolving does not duplicate.
        let retryTask = Task {
            await controller.submitManualCode(requiresCatalogWork: true) { code, fromCamera in
                requests.append((code, fromCamera))
                return await withCheckedContinuation { continuation in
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
            return ScanSessionResolution(outcome: .unknown(code: code), errorMessage: nil)
        }
        XCTAssertEqual(controller.waitMessage, ScanManualSubmission.busyMessage)
        XCTAssertEqual(controller.outcome, cameraAdded)
        XCTAssertEqual(requests.count, 3)

        let manualAdded = ScanSessionOutcome.added(
            name: "Gula Pasir",
            quantityText: "1",
            unitLabel: "kg",
            cartQuantityText: "1",
            cartLineCount: 2
        )
        secondContinuation?.resume(returning: ScanSessionResolution(outcome: manualAdded, errorMessage: nil))
        await retryTask.value

        XCTAssertFalse(controller.isWorking)
        XCTAssertNil(controller.waitMessage)
        XCTAssertEqual(controller.outcome, manualAdded)
        XCTAssertEqual(requests.map(\.code), ["0111", "0896123456789", "0098765"])
        XCTAssertEqual(requests.map(\.fromCamera), [false, true, false])
    }

    @MainActor
    func testCameraFailureClearsWaitMessageAndKeepsInputReadyForRetry() async {
        let controller = ScanFlowController(cooldown: 2)
        var cameraContinuation: CheckedContinuation<ScanSessionResolution, Never>?

        await withCheckedContinuation { entered in
            controller.handleDetection(["08960001"], requiresCatalogWork: true) { _, _ in
                await withCheckedContinuation { continuation in
                    cameraContinuation = continuation
                    entered.resume()
                }
            }
        }

        controller.manualCode = "001122"
        await controller.submitManualCode(requiresCatalogWork: true) { _, _ in
            ScanSessionResolution(outcome: .unknown(code: "001122"), errorMessage: nil)
        }
        XCTAssertEqual(controller.waitMessage, ScanManualSubmission.busyMessage)

        cameraContinuation?.resume(returning: ScanSessionResolution(outcome: nil, errorMessage: "Kode gagal diperiksa."))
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
}
