import Foundation
import LumaDomain
import LumaStore

/// Converts saved `Sale` snapshots and D19/D23 sample fixtures into
/// `PrintableReceipt` documents without mutating or recomputing stored facts.
enum ReceiptPrintConverter {
    static func fromSale(_ sale: Sale) -> PrintableReceipt {
        let discountLabel: String?
        let discountAmountText: String?
        if sale.hasDiscount {
            switch sale.discount {
            case .none:
                discountLabel = nil
                discountAmountText = nil
            case .amount:
                discountLabel = "Diskon"
                discountAmountText = "-\(MoneyDisplay.rupiah(sale.discountAmount))"
            case .percent(let basisPoints):
                discountLabel = "Diskon \(PercentText.text(basisPoints: basisPoints))%"
                discountAmountText = "-\(MoneyDisplay.rupiah(sale.discountAmount))"
            }
        } else {
            discountLabel = nil
            discountAmountText = nil
        }

        let taxLabel: String?
        let taxAmountText: String?
        if sale.hasTax {
            taxLabel = "PPN (\(PercentText.text(basisPoints: sale.taxRateBasisPoints))%)"
            taxAmountText = MoneyDisplay.rupiah(sale.taxAmount)
        } else {
            taxLabel = nil
            taxAmountText = nil
        }

        let lines = sale.lines.map { line in
            PrintableReceipt.Line(
                productName: line.productName,
                quantityAndUnitText: "\(line.displayQuantity.displayText) \(line.unitLabel) × \(MoneyDisplay.rupiah(line.unitPrice))",
                lineTotalText: MoneyDisplay.rupiah(line.lineGross)
            )
        }

        return PrintableReceipt(
            shopName: sale.shopName,
            headerLines: PrintableReceipt.splitLines(sale.receiptHeader),
            reference: sale.reference,
            dateText: ProductFormat.date(sale.occurredAt),
            isVoided: sale.isVoided,
            voidedAtText: sale.void.map { ProductFormat.date($0.voidedAt) },
            voidReason: sale.void?.reason,
            lines: lines,
            subtotalText: MoneyDisplay.rupiah(sale.subtotal),
            discountLabel: discountLabel,
            discountAmountText: discountAmountText,
            taxLabel: taxLabel,
            taxAmountText: taxAmountText,
            totalText: MoneyDisplay.rupiah(sale.total),
            paymentMethodText: sale.payment.method?.displayName ?? "Tanpa pembayaran",
            footerLines: PrintableReceipt.splitLines(sale.receiptFooter)
        )
    }

    static func fromTemplateSample(
        shopName: String,
        headerText: String?,
        footerText: String?,
        sample: ReceiptTemplateSettingsModel.SampleReceipt
    ) -> PrintableReceipt {
        let taxLabel: String?
        let taxAmountText: String?
        if sample.ppnRateBasisPoints > 0 {
            taxLabel = "PPN (\(PercentText.text(basisPoints: sample.ppnRateBasisPoints))%)"
            taxAmountText = MoneyDisplay.rupiah(sample.taxAmount)
        } else {
            taxLabel = nil
            taxAmountText = nil
        }

        let lines = sample.lines.map { line in
            PrintableReceipt.Line(
                productName: line.name,
                quantityAndUnitText: line.quantityAndPrice,
                lineTotalText: MoneyDisplay.rupiah(line.lineTotal)
            )
        }

        return PrintableReceipt(
            shopName: shopName,
            headerLines: PrintableReceipt.splitLines(headerText),
            reference: sample.reference,
            dateText: sample.dateText,
            lines: lines,
            subtotalText: MoneyDisplay.rupiah(sample.subtotal),
            discountLabel: "Diskon",
            discountAmountText: "-\(MoneyDisplay.rupiah(sample.discount))",
            taxLabel: taxLabel,
            taxAmountText: taxAmountText,
            totalText: MoneyDisplay.rupiah(sample.total),
            paymentMethodText: sample.paymentMethod,
            footerLines: PrintableReceipt.splitLines(footerText)
        )
    }
}
