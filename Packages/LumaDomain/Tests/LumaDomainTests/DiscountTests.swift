import XCTest
@testable import LumaDomain

/// SAL-02 and SAL-03 on Linux: discount, allocation and PPN, all integer
/// (Technical Requirements §3, Monetary calculation).
final class DiscountTests: XCTestCase {
    private func money(_ rupiah: Int64) -> Money { Money(rupiah: rupiah) }

    // MARK: - Discount amount

    func testTenPercentOfTenThousandIsOneThousand() throws {
        let discount = try Pricing.discountAmount(
            .percent(basisPoints: 1_000),
            subtotal: money(10_000)
        )
        XCTAssertEqual(discount, money(1_000))
    }

    func testFixedAmountIsTakenAsTyped() throws {
        let discount = try Pricing.discountAmount(.amount(money(2_500)), subtotal: money(10_000))
        XCTAssertEqual(discount, money(2_500))
    }

    func testAmountAndPercentAgreeOnTheSameValue() throws {
        let byAmount = try Pricing.discountAmount(.amount(money(1_500)), subtotal: money(10_000))
        let byPercent = try Pricing.discountAmount(
            .percent(basisPoints: 1_500),
            subtotal: money(10_000)
        )
        XCTAssertEqual(byAmount, byPercent)
    }

    func testPercentRoundsHalfUp() throws {
        // 50% of Rp1.005 is Rp502,5; posted money rounds up to Rp503.
        let discount = try Pricing.discountAmount(
            .percent(basisPoints: 5_000),
            subtotal: money(1_005)
        )
        XCTAssertEqual(discount, money(503))
    }

    func testTwoDecimalPercentIsExact() throws {
        // 11,5% of Rp10.000 is Rp1.150.
        let discount = try Pricing.discountAmount(
            .percent(basisPoints: 1_150),
            subtotal: money(10_000)
        )
        XCTAssertEqual(discount, money(1_150))
    }

    func testFullDiscountZeroesTheSubtotal() throws {
        let discount = try Pricing.discountAmount(
            .percent(basisPoints: Discount.maximumBasisPoints),
            subtotal: money(10_000)
        )
        XCTAssertEqual(discount, money(10_000))
    }

    func testNoDiscountRemovesNothing() throws {
        XCTAssertEqual(
            try Pricing.discountAmount(.none, subtotal: money(10_000)),
            .zero
        )
    }

    func testInvalidDiscountsAreRejected() {
        XCTAssertThrowsError(
            try Pricing.discountAmount(.percent(basisPoints: 10_001), subtotal: money(10_000))
        ) { XCTAssertEqual($0 as? PricingError, .percentOutOfRange) }

        XCTAssertThrowsError(
            try Pricing.discountAmount(.percent(basisPoints: -1), subtotal: money(10_000))
        ) { XCTAssertEqual($0 as? PricingError, .percentOutOfRange) }

        XCTAssertThrowsError(
            try Pricing.discountAmount(.amount(money(10_001)), subtotal: money(10_000))
        ) { XCTAssertEqual($0 as? PricingError, .discountAboveSubtotal) }

        XCTAssertThrowsError(
            try Pricing.discountAmount(.amount(money(-1)), subtotal: money(10_000))
        ) { XCTAssertEqual($0 as? PricingError, .negativeDiscount) }
    }

    // MARK: - Allocation

    func testAllocationSumsExactlyToTheDiscount() throws {
        let lines = [money(3_333), money(3_333), money(3_334)]
        let allocated = try Pricing.allocate(discount: money(1_000), to: lines)

        XCTAssertEqual(allocated.count, 3)
        XCTAssertEqual(allocated.reduce(0) { $0 + $1.rupiah }, 1_000)
        // Rp1.000 over Rp10.000: 333,3 / 333,3 / 333,4. The largest remainder
        // is the third line, so it takes the odd rupiah.
        XCTAssertEqual(allocated, [money(333), money(333), money(334)])
    }

    func testEqualLinesBreakTheTieBySavedOrder() throws {
        let allocated = try Pricing.allocate(
            discount: money(1),
            to: [money(500), money(500)]
        )
        XCTAssertEqual(allocated, [money(1), money(0)])
    }

    func testAnExactSplitIsAllocatedAsComputed() throws {
        let allocated = try Pricing.allocate(
            discount: money(1_000),
            to: [money(5_000), money(5_000)]
        )
        XCTAssertEqual(allocated, [money(500), money(500)])
    }

    func testZeroSubtotalAllocatesNothing() throws {
        let allocated = try Pricing.allocate(
            discount: .zero,
            to: [money(0), money(0)]
        )
        XCTAssertEqual(allocated, [.zero, .zero])
    }

    func testAllocatingMoreThanTheSubtotalIsRejected() {
        XCTAssertThrowsError(
            try Pricing.allocate(discount: money(1_001), to: [money(1_000)])
        ) { XCTAssertEqual($0 as? PricingError, .discountAboveSubtotal) }
    }

    func testAllocationNeverExceedsTheLineGross() throws {
        let lines = [money(1), money(999)]
        let allocated = try Pricing.allocate(discount: money(999), to: lines)
        XCTAssertEqual(allocated.reduce(0) { $0 + $1.rupiah }, 999)
        for (share, gross) in zip(allocated, lines) {
            XCTAssertLessThanOrEqual(share.rupiah, gross.rupiah)
        }
    }

    // MARK: - Tax

    func testTaxOnTheTaxableBase() throws {
        XCTAssertEqual(try Pricing.tax(base: money(9_000), rateBasisPoints: 1_100), money(990))
        XCTAssertEqual(try Pricing.tax(base: money(0), rateBasisPoints: 1_100), .zero)
        XCTAssertEqual(try Pricing.tax(base: money(9_000), rateBasisPoints: 0), .zero)
    }

    func testTaxRoundsHalfUp() throws {
        // 11% of Rp4.545 is Rp499,95; posted money rounds up.
        XCTAssertEqual(try Pricing.tax(base: money(4_545), rateBasisPoints: 1_100), money(500))
    }

    func testTaxRateOutsideTheRangeIsRejected() {
        XCTAssertThrowsError(try Pricing.tax(base: money(9_000), rateBasisPoints: 10_001)) {
            XCTAssertEqual($0 as? PricingError, .rateOutOfRange)
        }
    }

    // MARK: - The acceptance fixture

    func testTheWorkedFixture() throws {
        // Subtotal Rp10.000, 10% discount, 11% PPN: total Rp9.990.
        let priced = try Pricing.price(
            lineGross: [money(10_000)],
            discount: .percent(basisPoints: 1_000),
            taxRateBasisPoints: 1_100
        )
        XCTAssertEqual(priced.subtotal, money(10_000))
        XCTAssertEqual(priced.discount, money(1_000))
        XCTAssertEqual(priced.taxBase, money(9_000))
        XCTAssertEqual(priced.tax, money(990))
        XCTAssertEqual(priced.total, money(9_990))
        XCTAssertEqual(priced.allocatedDiscount, [money(1_000)])
    }

    func testTheFixtureWithAFixedAmountMatchesThePercentage() throws {
        let byPercent = try Pricing.price(
            lineGross: [money(10_000)],
            discount: .percent(basisPoints: 1_000),
            taxRateBasisPoints: 1_100
        )
        let byAmount = try Pricing.price(
            lineGross: [money(10_000)],
            discount: .amount(money(1_000)),
            taxRateBasisPoints: 1_100
        )
        XCTAssertEqual(byPercent.total, byAmount.total)
    }

    func testFullDiscountMakesTheTotalZero() throws {
        let priced = try Pricing.price(
            lineGross: [money(10_000)],
            discount: .percent(basisPoints: 10_000),
            taxRateBasisPoints: 1_100
        )
        XCTAssertEqual(priced.discount, money(10_000))
        XCTAssertEqual(priced.taxBase, .zero)
        XCTAssertEqual(priced.tax, .zero)
        XCTAssertEqual(priced.total, .zero)
    }

    func testTaxIsAppliedAfterTheDiscountNeverBefore() throws {
        let discountedFirst = try Pricing.price(
            lineGross: [money(10_000)],
            discount: .percent(basisPoints: 1_000),
            taxRateBasisPoints: 1_100
        )
        XCTAssertEqual(discountedFirst.total, money(9_990))

        // Applying PPN to the subtotal instead would give a different number.
        let taxOnSubtotal = try Pricing.tax(base: money(10_000), rateBasisPoints: 1_100)
        XCTAssertEqual(taxOnSubtotal, money(1_100))
        XCTAssertNotEqual(discountedFirst.total, money(10_000) .subtracting(money(1_000)).adding(taxOnSubtotal))
    }

    // MARK: - Multi-line cart and stored values

    func testAMultiLineCartKeepsTheAllocationAndTheTotal() throws {
        let priced = try Pricing.price(
            lineGross: [money(6_000), money(4_000)],
            discount: .percent(basisPoints: 1_000),
            taxRateBasisPoints: 1_100
        )
        XCTAssertEqual(priced.subtotal, money(10_000))
        XCTAssertEqual(priced.allocatedDiscount, [money(600), money(400)])
        XCTAssertEqual(priced.taxBase, money(9_000))
        XCTAssertEqual(priced.total, money(9_990))
    }

    func testTheSelectionRoundTripsThroughItsStoredColumns() throws {
        XCTAssertEqual(try Discount.stored(kind: "none", value: 0), Discount.none)
        XCTAssertEqual(try Discount.stored(kind: "amount", value: 2_500), Discount.amount(money(2_500)))
        XCTAssertEqual(
            try Discount.stored(kind: "percent", value: 1_150),
            Discount.percent(basisPoints: 1_150)
        )
        XCTAssertEqual(Discount.amount(money(2_500)).storedValue, 2_500)
        XCTAssertEqual(Discount.percent(basisPoints: 1_150).storedValue, 1_150)
        XCTAssertEqual(Discount.percent(basisPoints: 1_150).kind, .percent)
    }

    func testCorruptStoredSelectionsAreRejected() {
        XCTAssertThrowsError(try Discount.stored(kind: "percent", value: 10_001)) {
            XCTAssertEqual($0 as? PricingError, .percentOutOfRange)
        }
        XCTAssertThrowsError(try Discount.stored(kind: "amount", value: -5)) {
            XCTAssertEqual($0 as? PricingError, .negativeDiscount)
        }
        XCTAssertThrowsError(try Discount.stored(kind: "bogus", value: 5)) {
            XCTAssertEqual($0 as? PricingError, .invalidSelection)
        }
    }
}
