import XCTest
@testable import LumaDomain

/// The formatter the receipt uses. The negative case matters: a voided or
/// discounted receipt must read `-Rp1.000`, never `Rp-1.000`.
final class MoneyTextTests: XCTestCase {
    func testPositiveAndZeroAmounts() {
        XCTAssertEqual(MoneyText.rupiah(Money(rupiah: 0)), "Rp0")
        XCTAssertEqual(MoneyText.rupiah(Money(rupiah: 1_000)), "Rp1.000")
        XCTAssertEqual(MoneyText.rupiah(Money(rupiah: 12_345)), "Rp12.345")
        XCTAssertEqual(MoneyText.rupiah(Money(rupiah: 1_234_567)), "Rp1.234.567")
    }

    func testNegativeAmountsPutTheSignBeforeTheCurrency() {
        XCTAssertEqual(MoneyText.rupiah(Money(rupiah: -1_000)), "-Rp1.000")
        XCTAssertEqual(MoneyText.rupiah(Money(rupiah: -12_345)), "-Rp12.345")
        XCTAssertEqual(MoneyText.rupiah(Money(rupiah: -1)), "-Rp1")
    }

    func testGroupedDigits() {
        XCTAssertEqual(MoneyText.grouped(0), "0")
        XCTAssertEqual(MoneyText.grouped(999), "999")
        XCTAssertEqual(MoneyText.grouped(1_000), "1.000")
        XCTAssertEqual(MoneyText.grouped(-1_000), "-1.000")
    }

    func testCompactRupiahMatchesStitchStatFormat() {
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 0)), "Rp0")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 500)), "Rp500")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 192_000)), "Rp192rb")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 92_500)), "Rp92,5rb")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 999_949)), "Rp999,9rb")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 999_950)), "Rp1jt")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 999_999)), "Rp1jt")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 1_500_000)), "Rp1,5jt")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 2_000_000)), "Rp2jt")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: 999_950_000)), "Rp1m")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: -15_500)), "-Rp15,5rb")
        XCTAssertEqual(MoneyText.compactRupiah(Money(rupiah: -999_950)), "-Rp1jt")
    }
}
