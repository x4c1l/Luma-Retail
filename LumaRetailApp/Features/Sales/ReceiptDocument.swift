import SwiftUI
import LumaDomain
import LumaStore

/// The stored snapshot of one sale: header, lines and totals.
///
/// D17 wraps it in a screen of its own; D18 shows the same document under the
/// payment and stock facts, so the owner cancels exactly what they can see. It
/// renders stored rows only and recomputes nothing.
struct ReceiptDocument: View {
    let sale: Sale

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            VStack(spacing: 12) {
                ForEach(sale.lines) { line in
                    lineRow(line)
                }
            }

            Divider()

            totals

            if !trimmedFooter.isEmpty {
                Divider()

                Text(trimmedFooter)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.75))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("receipt-custom-footer")
            }
        }
    }

    // MARK: - Header

    private var trimmedHeader: String {
        sale.receiptHeader.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedFooter: String {
        sale.receiptFooter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(sale.shopName)
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)

            if !trimmedHeader.isEmpty {
                Text(trimmedHeader)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("receipt-custom-header")
            }

            Text(sale.reference)
                .font(.headline.monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
                .textSelection(.enabled)
                .accessibilityIdentifier("receipt-reference")

            Text(ProductFormat.date(sale.occurredAt))
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))

            if sale.isVoided {
                voidMarker
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    /// D17 marker (SAL-06): the word **Batal**, when and why, while the
    /// original amounts stay visible below.
    private var voidMarker: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Batal")
                .font(.caption.weight(.bold))
                .foregroundStyle(LumaTheme.paper)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(LumaTheme.amber, in: Capsule())

            if let record = sale.void {
                Text("Dibatalkan \(ProductFormat.date(record.voidedAt))")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                Text(record.reason)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Struk dibatalkan")
    }

    // MARK: - Lines and totals

    private func lineRow(_ line: SaleLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(line.productName)
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                Spacer(minLength: 8)
                Text(MoneyDisplay.rupiah(line.lineGross))
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
            }

            Text("\(line.displayQuantity.displayText) \(line.unitLabel) × \(MoneyDisplay.rupiah(line.unitPrice))")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var totals: some View {
        VStack(spacing: 8) {
            amountRow("Subtotal", value: sale.subtotal)
            if sale.hasDiscount {
                amountRow(discountLabel, value: Money(rupiah: -sale.discountAmount.rupiah))
            }
            if sale.hasTax {
                amountRow(
                    "PPN (\(PercentText.text(basisPoints: sale.taxRateBasisPoints))%)",
                    value: sale.taxAmount
                )
            }
            amountRow("Total", value: sale.total, emphasized: true)
            HStack {
                Text("Metode pembayaran")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                Spacer(minLength: 8)
                Text(sale.payment.method?.displayName ?? "Tanpa pembayaran")
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
            }
        }
    }

    /// `Diskon` for a nominal choice, `Diskon 10%` for a percentage.
    private var discountLabel: String {
        switch sale.discount {
        case .none:
            return "Diskon"
        case .amount:
            return "Diskon"
        case .percent(let basisPoints):
            return "Diskon \(PercentText.text(basisPoints: basisPoints))%"
        }
    }

    private func amountRow(
        _ label: String,
        value: Money,
        emphasized: Bool = false
    ) -> some View {
        HStack {
            Text(label)
                .font(emphasized ? LumaTheme.body.weight(.semibold) : LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(emphasized ? 1 : 0.7))
            Spacer(minLength: 8)
            Text(MoneyDisplay.rupiah(value))
                .font((emphasized ? Font.body.weight(.semibold) : Font.body).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
        }
    }
}
