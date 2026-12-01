import XCTest
@testable import LumaDomain

/// SCN-01 and CAT-02 on Linux: code normalization and the repeat-detection
/// rule. The camera itself is not involved.
final class BarcodeTextTests: XCTestCase {
    func testCodeIsKeptExactlyIncludingLeadingZeros() {
        XCTAssertEqual(BarcodeText.normalize("0123456789012"), "0123456789012")
        XCTAssertEqual(BarcodeText.normalize("0000000000000"), "0000000000000")
        XCTAssertEqual(BarcodeText.normalize(" 0896123456789\n"), "0896123456789")
        XCTAssertEqual(BarcodeText.normalize("ABC-128"), "ABC-128")
    }

    func testEmptyOrUnusableCodesAreRejected() {
        XCTAssertNil(BarcodeText.normalize(""))
        XCTAssertNil(BarcodeText.normalize("   "))
        XCTAssertNil(BarcodeText.normalize("012 345"), "inner whitespace is rejected by the store too")
        XCTAssertNil(BarcodeText.normalize(String(repeating: "9", count: 65)))
        XCTAssertTrue(BarcodeText.isValid(String(repeating: "9", count: 64)))
    }

    func testScanAndManualEntryNormalizeToTheSameText() {
        // Fixtures: a leading-zero EAN-13, an EAN-8, a UPC-E and a Code 128.
        let fixtures = ["0123456789012", "0896123", "04210005", "ABC-12345"]
        for code in fixtures {
            XCTAssertEqual(
                BarcodeText.normalize(code),
                BarcodeText.normalize("  \(code) "),
                "scan and manual text must agree for \(code)"
            )
        }
    }
}
