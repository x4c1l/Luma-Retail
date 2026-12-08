import SwiftUI
import LumaDomain
import LumaStore

/// The stored snapshot of one sale: centered header, dashed thermal rules,
/// item lines, totals, settlement method, and optional custom footer.
///
/// Visual contract: `d17_struk` (Glacier Blue) without cash-received or change
/// rows (Patra product decision seq 12508). D17 wraps it in a screen of its own;
/// D18 shows the same document under the payment and stock facts, so the owner
/// cancels exactly what they can see. It renders stored rows only and recomputes
/// nothing.
struct ReceiptDocument: View {
    let sale: Sale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            ReceiptDashedDivider()

            VStack(spacing: 10) {
                ForEach(sale.lines) { line in
                    lineRow(line)
                }
            }

            ReceiptDashedDivider()

            totals

            if !trimmedFooter.isEmpty {
                ReceiptDashedDivider()

                Text(trimmedFooter)
                    .font(LumaTheme.monoReceipt)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("receipt-custom-footer")
            }
        }
        .padding(20)
        .glacierCard()
    }

    // MARK: - Header

    private var trimmedHeader: String {
        sale.receiptHeader.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedFooter: String {
        sale.receiptFooter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var header: some View {
        VStack(spacing: 3) {
            Text(sale.shopName)
                .font(LumaTheme.titleMD)
                .foregroundStyle(LumaTheme.navyInk)
                .multilineTextAlignment(.center)

            if !trimmedHeader.isEmpty {
                Text(trimmedHeader)
                    .font(LumaTheme.monoReceipt.monospacedDigit())
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("receipt-custom-header")
            }

            Text(sale.reference)
                .font(LumaTheme.monoReceipt.monospacedDigit())
                .foregroundStyle(LumaTheme.navyInk)
                .textSelection(.enabled)
                .accessibilityIdentifier("receipt-reference")

            Text(ProductFormat.date(sale.occurredAt))
                .font(LumaTheme.monoReceipt.monospacedDigit())
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .multilineTextAlignment(.center)

            if sale.isVoided {
                voidMarker
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// D17 marker (SAL-06): the word **Batal**, when and why, while the
    /// original amounts stay visible below.
    private var voidMarker: some View {
        VStack(spacing: 2) {
            Text("Batal")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onError)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(LumaTheme.error, in: Capsule())

            if let record = sale.void {
                Text("Dibatalkan \(ProductFormat.date(record.voidedAt))")
                    .font(LumaTheme.monoReceipt.monospacedDigit())
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                Text(record.reason)
                    .font(LumaTheme.monoReceipt)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Struk dibatalkan")
    }

    // MARK: - Lines and totals

    private func lineRow(_ line: SaleLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.productName)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.navyInk)

                Text("\(line.displayQuantity.displayText) \(line.unitLabel) × \(MoneyDisplay.rupiah(line.unitPrice))")
                    .font(LumaTheme.monoReceipt.monospacedDigit())
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }

            Spacer(minLength: 8)

            Text(MoneyDisplay.rupiah(line.lineGross))
                .font(LumaTheme.monoReceipt.monospacedDigit())
                .foregroundStyle(LumaTheme.navyInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var totals: some View {
        VStack(spacing: 6) {
            amountRow("Subtotal", value: sale.subtotal, valueColor: LumaTheme.navyInk)

            if sale.hasDiscount {
                amountRow(
                    discountLabel,
                    value: Money(rupiah: -sale.discountAmount.rupiah),
                    valueColor: LumaTheme.error
                )
            }

            if sale.hasTax {
                amountRow(
                    "PPN (\(PercentText.text(basisPoints: sale.taxRateBasisPoints))%)",
                    value: sale.taxAmount,
                    valueColor: LumaTheme.navyInk
                )
            }

            HStack(alignment: .firstTextBaseline) {
                Text("Total")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                Spacer(minLength: 8)
                Text(MoneyDisplay.rupiah(sale.total))
                    .font(LumaTheme.headlineMD.monospacedDigit())
                    .foregroundStyle(LumaTheme.navyInk)
                    .accessibilityIdentifier("receipt-total")
            }
            .padding(.top, 2)

            HStack(alignment: .firstTextBaseline) {
                Text("Metode pembayaran")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                Spacer(minLength: 8)
                Text(sale.payment.method?.displayName ?? "Tanpa pembayaran")
                    .font(LumaTheme.monoReceipt.weight(.semibold))
                    .foregroundStyle(LumaTheme.navyInk)
                    .accessibilityIdentifier("receipt-payment-method")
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
        valueColor: Color
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Spacer(minLength: 8)
            Text(MoneyDisplay.rupiah(value))
                .font(LumaTheme.monoReceipt.monospacedDigit())
                .foregroundStyle(valueColor)
        }
    }
}

private struct ReceiptDashedDivider: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                path.move(to: CGPoint(x: 0, y: 0.5))
                path.addLine(to: CGPoint(x: proxy.size.width, y: 0.5))
            }
            .stroke(
                LumaTheme.outline,
                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
        }
        .frame(height: 1)
        .accessibilityHidden(true)
    }
}
