import SwiftUI
import LumaDomain
import LumaStore

/// D17 Struk: a saved sale rendered from its snapshots only.
///
/// Printing is not wired yet; the button is present but disabled and says so.
/// Closing hands control back to the caller: from D16 it ends the sale, from
/// D20 it returns to the list. There is no next-sale shortcut.
struct ReceiptView: View {
    @StateObject private var model: ReceiptModel

    private let onDone: () -> Void

    init(model: ReceiptModel, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            Group {
                if let sale = model.sale {
                    receipt(sale)
                } else if model.isLoading {
                    ProgressView("Memuat struk…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    unavailable
                }
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Struk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup", action: onDone)
                }
            }
        }
        .task { await model.load() }
    }

    // MARK: - Receipt

    private func receipt(_ sale: Sale) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(sale)

                VStack(spacing: 12) {
                    ForEach(sale.lines) { line in
                        lineRow(line)
                    }
                }

                Divider()

                totals(sale)
                actions
            }
            .padding(16)
        }
    }

    private func header(_ sale: Sale) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(sale.shopName)
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)

            Text(sale.reference)
                .font(.headline.monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
                .textSelection(.enabled)

            Text(ProductFormat.date(sale.occurredAt))
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))

            if sale.status == .voided {
                Text("DIBATALKAN")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(LumaTheme.paper)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LumaTheme.amber, in: Capsule())
                    .padding(.top, 4)
                    .accessibilityLabel("Struk dibatalkan")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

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

    private func totals(_ sale: Sale) -> some View {
        VStack(spacing: 8) {
            amountRow("Subtotal", value: sale.subtotal)
            if sale.hasDiscount {
                amountRow(discountLabel(sale), value: Money(rupiah: -sale.discountAmount.rupiah))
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
    private func discountLabel(_ sale: Sale) -> String {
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

    // MARK: - Actions

    private var actions: some View {
        VStack(spacing: 12) {
            Button {} label: {
                Label("Cetak struk", systemImage: "printer")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .disabled(true)
            .accessibilityHint("Pencetakan masuk tahap berikutnya")

            Text("Pencetakan masuk tahap berikutnya. Struk ini bisa dibuka tanpa printer.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
                .multilineTextAlignment(.center)

            Button(action: onDone) {
                Text("Selesai")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
        }
        .padding(.top, 8)
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
            Text(model.errorMessage ?? "Struk tidak ditemukan.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink)
                .multilineTextAlignment(.center)
            Button("Tutup", action: onDone)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
