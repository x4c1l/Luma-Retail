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
}
