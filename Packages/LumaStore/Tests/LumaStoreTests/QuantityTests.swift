import XCTest
import LumaDomain
@testable import LumaStore

final class QuantityTests: XCTestCase {
    func testParsesWholeAndFractionalValues() throws {
        XCTAssertEqual(try Quantity.parse("1").thousandths, 1_000)
        XCTAssertEqual(try Quantity.parse("1,5").thousandths, 1_500)
        XCTAssertEqual(try Quantity.parse("1.5").thousandths, 1_500)
        XCTAssertEqual(try Quantity.parse("0,25").thousandths, 250)
        XCTAssertEqual(try Quantity.parse(" 2,125 ").thousandths, 2_125)
        XCTAssertEqual(try Quantity.parse("-3").thousandths, -3_000)
    }

    func testRejectsUnsupportedPrecisionAndJunk() {
        XCTAssertThrowsError(try Quantity.parse("1,2345"))
        XCTAssertThrowsError(try Quantity.parse("1,2,3"))
        XCTAssertThrowsError(try Quantity.parse(""))
        XCTAssertThrowsError(try Quantity.parse("abc"))
        XCTAssertThrowsError(try Quantity.parse(",5"))
        XCTAssertThrowsError(try Quantity.parse("1 000"))
    }

    func testFormatsWithIndonesianDecimalComma() {
        XCTAssertEqual(Quantity(thousandths: 1_000).displayText, "1")
        XCTAssertEqual(Quantity(thousandths: 1_500).displayText, "1,5")
        XCTAssertEqual(Quantity(thousandths: 250).displayText, "0,25")
        XCTAssertEqual(Quantity(thousandths: 1_125).displayText, "1,125")
        XCTAssertEqual(Quantity(thousandths: 0).displayText, "0")
        XCTAssertEqual(Quantity(thousandths: -2_000).displayText, "-2")
    }

    func testRoundTripsThroughText() throws {
        for thousandths in [0, 1, 250, 1_500, 12_345, -2_000] {
            let quantity = Quantity(thousandths: Int64(thousandths))
            XCTAssertEqual(try Quantity.parse(quantity.displayText), quantity)
        }
    }
}
