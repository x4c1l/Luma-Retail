import XCTest
import LumaDomain
@testable import LumaStore

/// D04 Beranda hero & external details card presentation tests (`RPT-01/02`).
///
/// Verifies period-driven PPN visibility (PPN ON, PPN OFF, negative diff, and
/// mixed PPN+non-PPN period after shop settings toggle), missing/partial cost
/// coverage, void summaries, quiet days, and VoiceOver labels without relying
/// on UI extraction harnesses.
final class HomeSummaryPresentationTests: XCTestCase {
    func testPPNOnShowsBeforeTaxLabelAndTaxRowInDetailsCard() {
        let day = SalesDay(
            businessDate: "2026-12-03",
            netSales: Money(rupiah: 135_000),
            cashTotal: Money(rupiah: 15_540),
            qrisTotal: Money(rupiah: 134_310),
            saleCount: 2,
            voids: [],
            grossProfit: GrossProfit(
                amount: Money(rupiah: 28_000),
                costedProductCount: 4,
                eligibleProductCount: 4,
                hasMixedLineCoverage: false,
                hasEligibleLines: true
            )
        )

        let presentation = HomeSummaryPresentation(day: day)
        XCTAssertTrue(presentation.hasTaxDifference)
        XCTAssertEqual(presentation.heroNetPillTitle, "Total penjualan · sebelum PPN")
        XCTAssertEqual(presentation.heroNetVoiceOverLabel, "Total penjualan sebelum PPN Rp135.000")
        XCTAssertEqual(presentation.cashVoiceOverLabel, "Tunai tercatat termasuk PPN Rp15.540")
        XCTAssertEqual(presentation.qrisVoiceOverLabel, "QRIS tercatat termasuk PPN Rp134.310")
        XCTAssertEqual(presentation.countVoiceOverLabel, "Transaksi 2")
        XCTAssertTrue(presentation.showsDetailsCard)
        XCTAssertEqual(presentation.taxDifference?.title, "PPN dalam pembayaran")
        XCTAssertEqual(presentation.taxDifference?.amountText, "Rp14.850")
        XCTAssertEqual(
            presentation.taxDifference?.voiceOverText,
            "PPN dalam pembayaran Rp14.850. Total pembayaran Tunai dan QRIS Rp149.850, lebih besar dari total penjualan sebelum PPN Rp135.000."
        )
        XCTAssertEqual(presentation.profitTitle, "Estimasi laba kotor")
        XCTAssertEqual(presentation.profitAmountText, "Rp28.000")
        XCTAssertNil(presentation.profitCoverageText)
        XCTAssertNil(presentation.profitNoteText)
        XCTAssertFalse(presentation.isProfitNoteWarning)
        XCTAssertNil(presentation.voidSummaryText)
    }

    func testPPNOffHidesTaxRowAndUsesCleanTotalLabelWhileKeepingProfit() {
        let day = SalesDay(
            businessDate: "2026-12-03",
            netSales: Money(rupiah: 135_000),
            cashTotal: Money(rupiah: 14_000),
            qrisTotal: Money(rupiah: 121_000),
            saleCount: 2,
            voids: [],
            grossProfit: GrossProfit(
                amount: Money(rupiah: 28_000),
                costedProductCount: 4,
                eligibleProductCount: 4,
                hasMixedLineCoverage: false,
                hasEligibleLines: true
            )
        )

        let presentation = HomeSummaryPresentation(day: day)
        XCTAssertFalse(presentation.hasTaxDifference)
        XCTAssertEqual(presentation.heroNetPillTitle, "Total penjualan")
        XCTAssertEqual(presentation.heroNetVoiceOverLabel, "Total penjualan Rp135.000")
        XCTAssertEqual(presentation.cashVoiceOverLabel, "Tunai tercatat Rp14.000")
        XCTAssertEqual(presentation.qrisVoiceOverLabel, "QRIS tercatat Rp121.000")
        XCTAssertTrue(presentation.showsDetailsCard)
        XCTAssertNil(presentation.taxDifference)
        XCTAssertEqual(presentation.profitAmountText, "Rp28.000")
    }

    func testNoCostAndPartialCoverageWithVoidsRemainLegibleWithoutPPN() {
        let voided = VoidedSale(
            id: UUID(),
            saleID: UUID(),
            reference: "LR-20261203-0001",
            saleBusinessDate: "2026-12-03",
            method: .cash,
            netAmount: Money(rupiah: 10_000),
            total: Money(rupiah: 10_000),
            reason: "Salah pencet",
            voidedAt: Date()
        )
        let noCostDay = SalesDay(
            businessDate: "2026-12-03",
            netSales: Money(rupiah: 20_000),
            cashTotal: Money(rupiah: 20_000),
            qrisTotal: .zero,
            saleCount: 1,
            voids: [voided],
            grossProfit: GrossProfit(
                amount: nil,
                costedProductCount: 0,
                eligibleProductCount: 2,
                hasMixedLineCoverage: false,
                hasEligibleLines: true
            )
        )

        let noCostPresentation = HomeSummaryPresentation(day: noCostDay)
        XCTAssertNil(noCostPresentation.taxDifference)
        XCTAssertTrue(noCostPresentation.showsDetailsCard)
        XCTAssertEqual(noCostPresentation.profitAmountText, "—")
        XCTAssertNil(noCostPresentation.profitCoverageText)
        XCTAssertEqual(noCostPresentation.profitNoteText, "Harga modal belum tercatat.")
        XCTAssertTrue(noCostPresentation.isProfitNoteWarning)
        XCTAssertEqual(
            noCostPresentation.voidSummaryText,
            "Dibatalkan hari ini: 1 transaksi · Rp10.000"
        )

        let partialCostDay = SalesDay(
            businessDate: "2026-12-03",
            netSales: Money(rupiah: 50_000),
            cashTotal: Money(rupiah: 50_000),
            qrisTotal: .zero,
            saleCount: 2,
            voids: [],
            grossProfit: GrossProfit(
                amount: Money(rupiah: 12_000),
                costedProductCount: 1,
                eligibleProductCount: 2,
                hasMixedLineCoverage: true,
                hasEligibleLines: true
            )
        )

        let partialPresentation = HomeSummaryPresentation(day: partialCostDay)
        XCTAssertEqual(
            partialPresentation.profitCoverageText,
            "Harga modal tercatat untuk 1 dari 2 produk terjual."
        )
        XCTAssertEqual(
            partialPresentation.profitNoteText,
            "Sebagian transaksi memiliki harga modal."
        )
        XCTAssertFalse(partialPresentation.isProfitNoteWarning)
    }

    func testNegativeDifferenceUsesNeutralSelisihCopyWithoutClaimingRefund() {
        let voided = VoidedSale(
            id: UUID(),
            saleID: UUID(),
            reference: "LR-20261202-0009",
            saleBusinessDate: "2026-12-02",
            method: .qris,
            netAmount: Money(rupiah: 9_000),
            total: Money(rupiah: 9_990),
            reason: "Batal pagi",
            voidedAt: Date()
        )
        let day = SalesDay(
            businessDate: "2026-12-03",
            netSales: Money(rupiah: -9_000),
            cashTotal: .zero,
            qrisTotal: Money(rupiah: -9_990),
            saleCount: 0,
            voids: [voided],
            grossProfit: GrossProfit(
                amount: Money(rupiah: -3_000),
                costedProductCount: 1,
                eligibleProductCount: 1,
                hasMixedLineCoverage: false,
                hasEligibleLines: true,
                isReversalOnly: true
            )
        )

        let presentation = HomeSummaryPresentation(day: day)
        XCTAssertTrue(presentation.showsDetailsCard)
        XCTAssertTrue(presentation.hasTaxDifference)
        XCTAssertEqual(presentation.heroNetPillTitle, "Total penjualan · sebelum PPN")
        XCTAssertEqual(presentation.taxDifference?.title, "Selisih PPN pembayaran")
        XCTAssertEqual(presentation.taxDifference?.amountText, "-Rp990")
        XCTAssertEqual(
            presentation.taxDifference?.voiceOverText,
            "Selisih PPN pembayaran -Rp990. Total pembayaran Tunai dan QRIS -Rp9.990, lebih kecil dari total penjualan sebelum PPN -Rp9.000."
        )
        XCTAssertEqual(
            presentation.voidSummaryText,
            "Dibatalkan hari ini: 1 transaksi · Rp9.990"
        )
    }

    func testQuietDayHidesDetailsCardCompletely() {
        let quietDay = SalesDay(
            businessDate: "2026-12-03",
            netSales: .zero,
            cashTotal: .zero,
            qrisTotal: .zero,
            saleCount: 0,
            voids: [],
            grossProfit: .unknown
        )

        let presentation = HomeSummaryPresentation(day: quietDay)
        XCTAssertFalse(presentation.hasTaxDifference)
        XCTAssertEqual(presentation.heroNetPillTitle, "Total penjualan")
        XCTAssertFalse(presentation.showsDetailsCard)
        XCTAssertNil(presentation.taxDifference)
        XCTAssertNil(presentation.voidSummaryText)
    }

    /// Real SQLite test proving mixed-period PPN explanation survives turning
    /// PPN OFF in shop settings mid-day, and contrasting with pure PPN OFF.
    func testMixedPeriodWithPPNToggledOffRetainsTaxDifferenceExplanation() async throws {
        let db = try makeTestDatabase()
        let store = try db.open()
        var shop = try Shop(
            name: "Luma",
            timeZoneIdentifier: "Asia/Jakarta",
            ppnEnabled: true,
            ppnRateBasisPoints: 1_100
        )
        try await store.saveShop(shop)
        let coffee = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 10_000,
                openingQuantity: Quantity(thousandths: 50_000),
                openingCostRupiah: 6_000
            )
        )
        let noCostTea = try await store.createProduct(
            ProductDraft(
                name: "Teh Tubruk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 5_000,
                openingQuantity: Quantity(thousandths: 50_000)
            )
        )

        // Sale 1 while PPN ON (11%): net 10.000, paid 11.100, cost 6.000.
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 1_000)
        _ = try await store.checkout(CheckoutRequest(checkoutID: UUID(), method: .cash))

        // Owner disables PPN mid-day, then records Sale 2 without cost: net 5.000, paid 5.000.
        shop.ppnEnabled = false
        shop.ppnRateBasisPoints = 0
        try await store.saveShop(shop)
        _ = try await store.addToCart(productID: noCostTea.id, quantityThousandths: 1_000)
        _ = try await store.checkout(
            CheckoutRequest(checkoutID: UUID(), method: .qris, confirmedAt: Date())
        )

        let mixedDay = try await store.todaysSalesDay()
        let presentation = HomeSummaryPresentation(day: mixedDay)

        XCTAssertTrue(presentation.hasTaxDifference)
        XCTAssertEqual(presentation.heroNetPillTitle, "Total penjualan · sebelum PPN")
        XCTAssertEqual(presentation.taxDifference?.title, "PPN dalam pembayaran")
        XCTAssertEqual(presentation.taxDifference?.amountText, "Rp1.100")
        XCTAssertEqual(presentation.profitAmountText, "Rp4.000")
        XCTAssertEqual(
            presentation.profitCoverageText,
            "Harga modal tercatat untuk 1 dari 2 produk terjual."
        )
        XCTAssertNil(presentation.profitNoteText)
        XCTAssertFalse(presentation.isProfitNoteWarning)

        await store.close()
        _ = db
    }
}
