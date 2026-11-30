import XCTest
import LumaDomain

final class CartMathTests: XCTestCase {
    func testLineGrossMultipliesPriceAndQuantity() throws {
        XCTAssertEqual(
            try CartMath.lineGross(unitPriceRupiah: 10_000, quantityThousandths: 1_500),
            Money(rupiah: 15_000)
        )
        XCTAssertEqual(
            try CartMath.lineGross(unitPriceRupiah: 2_500, quantityThousandths: 3_000),
            Money(rupiah: 7_500)
        )
        XCTAssertEqual(
            try CartMath.lineGross(unitPriceRupiah: 0, quantityThousandths: 1_000),
            Money.zero
        )
    }

    func testLineGrossRoundsHalfUp() throws {
        // Rp3.333 × 0,5 = Rp1.666,5 -> Rp1.667.
        XCTAssertEqual(
            try CartMath.lineGross(unitPriceRupiah: 3_333, quantityThousandths: 500),
            Money(rupiah: 1_667)
        )
        // Rp999 × 0,5 = Rp499,5 -> Rp500.
        XCTAssertEqual(
            try CartMath.lineGross(unitPriceRupiah: 999, quantityThousandths: 500),
            Money(rupiah: 500)
        )
        // Rp1 × 0,5 = Rp0,5 -> Rp1.
        XCTAssertEqual(
            try CartMath.lineGross(unitPriceRupiah: 1, quantityThousandths: 500),
            Money(rupiah: 1)
        )
        // Rp1.500 × 0,001 = Rp1,5 -> Rp2.
        XCTAssertEqual(
            try CartMath.lineGross(unitPriceRupiah: 1_500, quantityThousandths: 1),
            Money(rupiah: 2)
        )
        // Rp400 × 0,001 = Rp0,4 -> Rp0.
        XCTAssertEqual(
            try CartMath.lineGross(unitPriceRupiah: 400, quantityThousandths: 1),
            Money.zero
        )
    }

    func testWorkedFixtureFromTechnicalRequirements() throws {
        // 0,5 kg at Rp10.000/kg twice becomes 1,0 kg on one line.
        let line = CartLineInput(unitPriceRupiah: 10_000, quantityThousandths: 1_000)
        XCTAssertEqual(try CartMath.lineGross(line), Money(rupiah: 10_000))

        let totals = try CartMath.totals(for: [line])
        XCTAssertEqual(totals.subtotal, Money(rupiah: 10_000))
        XCTAssertEqual(totals.lineGross, [Money(rupiah: 10_000)])
    }

    func testSubtotalSumsEveryLine() throws {
        let totals = try CartMath.totals(for: [
            CartLineInput(unitPriceRupiah: 2_500, quantityThousandths: 2_000),
            CartLineInput(unitPriceRupiah: 3_333, quantityThousandths: 500),
            CartLineInput(unitPriceRupiah: 1, quantityThousandths: 1_000)
        ])
        XCTAssertEqual(totals.lineGross, [
            Money(rupiah: 5_000),
            Money(rupiah: 1_667),
            Money(rupiah: 1)
        ])
        XCTAssertEqual(totals.subtotal, Money(rupiah: 6_668))
    }

    func testEmptyCartHasZeroTotal() throws {
        let totals = try CartMath.totals(for: [])
        XCTAssertEqual(totals.subtotal, .zero)
        XCTAssertEqual(totals.lineGross, [])
    }

    func testRejectsNegativePriceAndNonPositiveQuantity() {
        XCTAssertThrowsError(
            try CartMath.lineGross(unitPriceRupiah: -1, quantityThousandths: 1_000)
        ) { error in
            XCTAssertEqual(error as? CartMathError, .negativePrice)
        }
        XCTAssertThrowsError(
            try CartMath.lineGross(unitPriceRupiah: 1_000, quantityThousandths: 0)
        ) { error in
            XCTAssertEqual(error as? CartMathError, .nonPositiveQuantity)
        }
        XCTAssertThrowsError(
            try CartMath.lineGross(unitPriceRupiah: 1_000, quantityThousandths: -1_000)
        ) { error in
            XCTAssertEqual(error as? CartMathError, .nonPositiveQuantity)
        }
    }

    func testRejectsOverflowInsteadOfWrapping() {
        XCTAssertThrowsError(
            try CartMath.lineGross(
                unitPriceRupiah: Int64.max / 2,
                quantityThousandths: 1_000
            )
        ) { error in
            XCTAssertEqual(error as? CartMathError, .overflow)
        }
        XCTAssertThrowsError(
            try CartMath.totals(for: [
                CartLineInput(unitPriceRupiah: Int64.max / 2, quantityThousandths: 1_000),
                CartLineInput(unitPriceRupiah: Int64.max / 2, quantityThousandths: 1_000)
            ])
        ) { error in
            XCTAssertEqual(error as? CartMathError, .overflow)
        }
    }
}
