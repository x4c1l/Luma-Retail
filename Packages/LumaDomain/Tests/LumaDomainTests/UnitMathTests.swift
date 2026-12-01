import XCTest
@testable import LumaDomain

/// CAT-03/SAL-01: the unit factor and quantity rules, exercised as pure
/// integer arithmetic.
final class UnitMathTests: XCTestCase {
    private let baseRule = UnitMath.Rule(
        factorThousandths: 1_000,
        isBase: true,
        baseIncrementThousandths: 1_000
    )
    private let boxRule = UnitMath.Rule(
        factorThousandths: 40_000,
        isBase: false,
        baseIncrementThousandths: 1_000
    )

    func testAFactorConvertsToBaseQuantityExactly() throws {
        XCTAssertEqual(
            try UnitMath.baseQuantity(quantityThousandths: 2_000, factorThousandths: 40_000),
            80_000
        )
        XCTAssertEqual(
            try UnitMath.baseQuantity(quantityThousandths: 500, factorThousandths: 1_000),
            500
        )
        XCTAssertEqual(
            try UnitMath.baseQuantity(quantityThousandths: 1_000, factorThousandths: 1_500),
            1_500
        )
    }

    func testANonRepresentableConversionIsRefused() {
        XCTAssertThrowsError(
            try UnitMath.baseQuantity(quantityThousandths: 1, factorThousandths: 1_500)
        ) {
            XCTAssertEqual($0 as? UnitError, .nonRepresentableConversion)
        }
    }

    func testOverflowIsRefusedInsteadOfClamped() {
        XCTAssertThrowsError(
            try UnitMath.baseQuantity(
                quantityThousandths: Int64.max,
                factorThousandths: 40_000
            )
        ) {
            XCTAssertEqual($0 as? UnitError, .overflow)
        }
    }

    func testBaseUnitSellsInIncrementStepsIncludingFractions() throws {
        let halfKilo = UnitMath.Rule(
            factorThousandths: 1_000,
            isBase: true,
            baseIncrementThousandths: 500
        )
        XCTAssertEqual(
            try UnitMath.validatedQuantity(500, rule: halfKilo),
            500
        )
        XCTAssertThrowsError(try UnitMath.validatedQuantity(750, rule: halfKilo)) {
            XCTAssertEqual($0 as? UnitError, .incrementMismatch)
        }
    }

    func testAnAlternativeUnitSellsOnlyWholeUnits() throws {
        XCTAssertEqual(
            try UnitMath.validatedQuantity(1_000, rule: boxRule),
            40_000
        )
        XCTAssertThrowsError(try UnitMath.validatedQuantity(1_500, rule: boxRule)) {
            XCTAssertEqual($0 as? UnitError, .quantityNotWholeUnit)
        }
        XCTAssertThrowsError(try UnitMath.validatedQuantity(250, rule: boxRule)) {
            XCTAssertEqual($0 as? UnitError, .quantityNotWholeUnit)
        }
    }

    func testAnAlternativeUnitMustStillRespectTheBaseIncrement() {
        let oddRule = UnitMath.Rule(
            factorThousandths: 1_500,
            isBase: false,
            baseIncrementThousandths: 1_000
        )
        XCTAssertThrowsError(try UnitMath.validatedQuantity(1_000, rule: oddRule)) {
            XCTAssertEqual($0 as? UnitError, .incrementMismatch)
        }
        XCTAssertEqual(
            try UnitMath.validatedQuantity(2_000, rule: oddRule),
            3_000
        )
    }

    func testZeroAndNegativeQuantitiesAreRefused() {
        XCTAssertThrowsError(try UnitMath.validatedQuantity(0, rule: baseRule)) {
            XCTAssertEqual($0 as? UnitError, .nonPositiveQuantity)
        }
        XCTAssertThrowsError(try UnitMath.validatedQuantity(-1_000, rule: baseRule)) {
            XCTAssertEqual($0 as? UnitError, .nonPositiveQuantity)
        }
    }

    func testAUnitFactorMustBePositive() {
        XCTAssertThrowsError(try UnitMath.baseQuantity(quantityThousandths: 1_000, factorThousandths: 0)) {
            XCTAssertEqual($0 as? UnitError, .invalidFactor)
        }
        XCTAssertThrowsError(
            try UnitMath.baseQuantity(quantityThousandths: 1_000, factorThousandths: -1_000)
        ) {
            XCTAssertEqual($0 as? UnitError, .invalidFactor)
        }
    }

    func testReceiptQuantityIsRecoveredFromTheStoredBaseQuantity() throws {
        XCTAssertEqual(
            try UnitMath.unitQuantity(baseThousandths: 80_000, factorThousandths: 40_000),
            2_000
        )
        XCTAssertEqual(
            try UnitMath.unitQuantity(baseThousandths: 500, factorThousandths: 1_000),
            500
        )
        XCTAssertThrowsError(
            try UnitMath.unitQuantity(baseThousandths: 1_000, factorThousandths: 3_000)
        ) {
            XCTAssertEqual($0 as? UnitError, .nonRepresentableConversion)
        }
    }

    func testEquivalenceTextIsTheFactorInBaseUnits() {
        XCTAssertEqual(UnitMath.equivalenceText(factorThousandths: 40_000), "40")
        XCTAssertEqual(UnitMath.equivalenceText(factorThousandths: 1_500), "1,5")
        XCTAssertEqual(UnitMath.equivalenceText(factorThousandths: 5_000), "5")
        XCTAssertNil(UnitMath.equivalenceText(factorThousandths: 0))
    }
}
