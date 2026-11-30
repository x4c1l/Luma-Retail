import XCTest
@testable import LumaDomain

final class MoneyTests: XCTestCase {
    func testAddingAndSubtractingStayInWholeRupiah() {
        let base = Money(rupiah: 10_000)

        XCTAssertEqual(base.adding(Money(rupiah: 2_500)).rupiah, 12_500)
        XCTAssertEqual(base.subtracting(Money(rupiah: 1_000)).rupiah, 9_000)
    }

    func testZeroAndOrdering() {
        XCTAssertTrue(Money.zero.isZero)
        XCTAssertFalse(Money(rupiah: 1).isZero)
        XCTAssertLessThan(Money(rupiah: 9_990), Money(rupiah: 10_000))
    }
}
