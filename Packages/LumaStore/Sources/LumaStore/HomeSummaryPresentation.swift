import Foundation
import LumaDomain

/// Pure presentation model for D04 Beranda's main revenue hero card and the
/// external business summary card rendered below it (`RPT-01/02`, Patra's D04
/// layout decision).
///
/// Reads only period transaction totals from `SalesDay` rather than live shop
/// settings so historical periods containing PPN transactions still stay
/// explained even if PPN is toggled off later, while zero-tax periods hide the
/// PPN line completely without leaving blank space.
public struct HomeSummaryPresentation: Equatable, Sendable {
    public struct TaxDifferenceCopy: Equatable, Sendable {
        public let title: String
        public let amountText: String
        public let voiceOverText: String

        public init(title: String, amountText: String, voiceOverText: String) {
            self.title = title
            self.amountText = amountText
            self.voiceOverText = voiceOverText
        }
    }

    public let hasTaxDifference: Bool
    public let heroNetPillTitle: String
    public let heroNetVoiceOverLabel: String
    public let cashVoiceOverLabel: String
    public let qrisVoiceOverLabel: String
    public let countVoiceOverLabel: String
    public let showsDetailsCard: Bool
    public let taxDifference: TaxDifferenceCopy?
    public let profitTitle: String
    public let profitAmountText: String
    public let profitVoiceOverLabel: String
    public let profitCoverageText: String?
    public let profitNoteText: String?
    public let isProfitNoteWarning: Bool
    public let voidSummaryText: String?

    public init(day: SalesDay) {
        let diff = day.recordedTotal.rupiah - day.netSales.rupiah
        let hasTaxDiff = diff != 0
        self.hasTaxDifference = hasTaxDiff

        let netText = MoneyText.rupiah(day.netSales)
        let cashText = MoneyText.rupiah(day.cashTotal)
        let qrisText = MoneyText.rupiah(day.qrisTotal)
        let recordedText = MoneyText.rupiah(day.recordedTotal)

        self.heroNetPillTitle = hasTaxDiff ? "Total penjualan · sebelum PPN" : "Total penjualan"
        self.heroNetVoiceOverLabel = hasTaxDiff
            ? "Total penjualan sebelum PPN \(netText)"
            : "Total penjualan \(netText)"
        self.cashVoiceOverLabel = hasTaxDiff
            ? "Tunai tercatat termasuk PPN \(cashText)"
            : "Tunai tercatat \(cashText)"
        self.qrisVoiceOverLabel = hasTaxDiff
            ? "QRIS tercatat termasuk PPN \(qrisText)"
            : "QRIS tercatat \(qrisText)"
        self.countVoiceOverLabel = "Transaksi \(day.saleCount)"

        self.showsDetailsCard = !day.isQuiet || day.voidCount > 0

        if diff > 0 {
            let diffText = MoneyText.rupiah(Money(rupiah: diff))
            self.taxDifference = TaxDifferenceCopy(
                title: "PPN dalam pembayaran",
                amountText: diffText,
                voiceOverText: "PPN dalam pembayaran \(diffText). Total pembayaran Tunai dan QRIS \(recordedText), lebih besar dari total penjualan sebelum PPN \(netText)."
            )
        } else if diff < 0 {
            let diffText = MoneyText.rupiah(Money(rupiah: diff))
            self.taxDifference = TaxDifferenceCopy(
                title: "Selisih PPN pembayaran",
                amountText: diffText,
                voiceOverText: "Selisih PPN pembayaran \(diffText). Total pembayaran Tunai dan QRIS \(recordedText), lebih kecil dari total penjualan sebelum PPN \(netText)."
            )
        } else {
            self.taxDifference = nil
        }

        let profit = day.grossProfit
        let formattedProfit = profit.amount.map(MoneyText.rupiah) ?? "—"
        self.profitTitle = "Estimasi laba kotor"
        self.profitAmountText = formattedProfit
        self.profitVoiceOverLabel = "Estimasi laba kotor \(formattedProfit)"
        self.profitCoverageText = profit.coverageText
        self.profitNoteText = !day.isQuiet ? profit.noteText : nil
        self.isProfitNoteWarning = profit.hasNoRecordedCost
        self.voidSummaryText = day.voidCount > 0
            ? "Dibatalkan hari ini: \(day.voidCount) transaksi · \(MoneyText.rupiah(day.voidedTotal))"
            : nil
    }
}
