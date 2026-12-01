import XCTest
@testable import LumaDomain

/// The one percentage parser behind the PPN setting and the D15 discount field.
final class PercentTextTests: XCTestCase {
    func testWholeAndDecimalPercentages() throws {
        XCTAssertEqual(try PercentText.basisPoints(from: "0"), 0)
        XCTAssertEqual(try PercentText.basisPoints(from: "11"), 1_100)
        XCTAssertEqual(try PercentText.basisPoints(from: "11,5"), 1_150)
        XCTAssertEqual(try PercentText.basisPoints(from: "11,05"), 1_105)
        XCTAssertEqual(try PercentText.basisPoints(from: "11.5"), 1_150)
        XCTAssertEqual(try PercentText.basisPoints(from: "100"), 10_000)
        XCTAssertEqual(try PercentText.basisPoints(from: "100,00"), 10_000)
        XCTAssertEqual(try PercentText.basisPoints(from: " 10 % "), 1_000)
        XCTAssertEqual(try PercentText.basisPoints(from: " 0,5"), 50)
    }

    func testThreeDecimalsAreRefused() {
        XCTAssertThrowsError(try PercentText.basisPoints(from: "10,555")) {
            XCTAssertEqual($0 as? PricingError, .tooManyDecimals)
        }
    }

    func testOutOfRangeAndMalformedTextAreRefused() {
        XCTAssertThrowsError(try PercentText.basisPoints(from: "100,5")) {
            XCTAssertEqual($0 as? PricingError, .percentOutOfRange)
        }
        XCTAssertThrowsError(try PercentText.basisPoints(from: "101")) {
            XCTAssertEqual($0 as? PricingError, .percentOutOfRange)
        }
        XCTAssertThrowsError(try PercentText.basisPoints(from: "-1")) {
            XCTAssertEqual($0 as? PricingError, .invalidNumber)
        }
        XCTAssertThrowsError(try PercentText.basisPoints(from: "")) {
            XCTAssertEqual($0 as? PricingError, .invalidNumber)
        }
        XCTAssertThrowsError(try PercentText.basisPoints(from: "10,5,5")) {
            XCTAssertEqual($0 as? PricingError, .invalidNumber)
        }
        XCTAssertThrowsError(try PercentText.basisPoints(from: "sepuluh")) {
            XCTAssertEqual($0 as? PricingError, .invalidNumber)
        }
        XCTAssertThrowsError(try PercentText.basisPoints(from: "1,2,3")) {
            XCTAssertEqual($0 as? PricingError, .invalidNumber)
        }
    }

    /// LR-3.1 QA F3: a 23-digit number is an input error, not a silent zero.
    func testNumberTooLongForAnIntegerIsRefused() {
        XCTAssertThrowsError(try PercentText.basisPoints(from: "11111111111111111111111")) {
            XCTAssertEqual($0 as? PricingError, .invalidNumber)
        }
        XCTAssertThrowsError(try PercentText.basisPoints(from: "99999999999999999999,5")) {
            XCTAssertEqual($0 as? PricingError, .invalidNumber)
        }
    }

    func testFieldTextRoundTrips() throws {
        for basisPoints in [0, 5, 50, 1_100, 1_150, 1_105, 10_000] {
            let text = PercentText.text(basisPoints: basisPoints)
            XCTAssertEqual(try PercentText.basisPoints(from: text), basisPoints)
        }
        XCTAssertEqual(PercentText.text(basisPoints: 1_100), "11")
        XCTAssertEqual(PercentText.text(basisPoints: 1_150), "11,5")
        XCTAssertEqual(PercentText.text(basisPoints: 1_105), "11,05")
    }

    func testAParsedDiscountIsPriced() throws {
        let basisPoints = try PercentText.basisPoints(from: "10")
        let priced = try Pricing.price(
            lineGross: [Money(rupiah: 10_000)],
            discount: .percent(basisPoints: basisPoints),
            taxRateBasisPoints: 1_100
        )
        XCTAssertEqual(priced.total, Money(rupiah: 9_990))
    }
}
