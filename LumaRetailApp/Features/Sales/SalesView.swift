import SwiftUI
import LumaDomain
import LumaStore

/// D20 Penjualan: the newest saved sales, each opening its D18 detail, which
/// carries the stored receipt and the full-void action.
///
/// This is the entry point that proves a receipt survives a relaunch and that a
/// paid sale can be cancelled. Period filters, summaries and day grouping
/// arrive in 4.1.
struct SalesView: View {
    let cart: CartModel
    @ObservedObject var sales: SalesHistoryModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore

    @State private var showCart = false
    @State private var selected: SaleSummary?

    var body: some View {
        NavigationStack {
            Group {
                if sales.summaries.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Penjualan")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Jual Cepat", systemImage: "cart") { showCart = true }
                        .accessibilityIdentifier("sales-quick-sale")
                }
            }
            .onAppear {
                Task { await sales.load() }
            }
            .sheet(isPresented: $showCart, onDismiss: {
                Task { await sales.load() }
            }) {
                CartView(model: cart, catalog: catalog, scanner: scanner)
            }
            .sheet(item: $selected, onDismiss: {
                // A void changes the row marker, so the list is re-read when the
                // detail sheet closes.
                Task { await sales.load() }
            }) { summary in
                SaleDetailView(
                    model: sales.detailModel(for: summary),
                    onDone: { selected = nil }
                )
            }
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                SalesDayCard(day: sales.today)
                    .padding(.bottom, 8)

                if let errorMessage = sales.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ForEach(sales.summaries) { summary in
                    Button { selected = summary } label: {
                        SaleRow(summary: summary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sales-row")
                }
            }
            .padding(16)
        }
        .refreshable { await sales.load() }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            SalesDayCard(day: sales.today)

            if sales.isLoading {
                ProgressView("Memuat penjualan…")
            } else {
                Image(systemName: "receipt")
                    .font(.system(size: 40))
                    .foregroundStyle(LumaTheme.ink.opacity(0.35))

                Text("Belum ada penjualan")
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)

                Text("Transaksi yang tersimpan akan muncul di sini dan bisa dibuka lagi sebagai struk.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)

                if let errorMessage = sales.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                }

                Button(action: { showCart = true }) {
                    Label("Jual Cepat", systemImage: "cart")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("sales-quick-sale")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One row of a sales list: reference, time, total and tender. Shared by the
/// Penjualan list and Beranda's recent activity so a sale reads the same way.
struct SaleRow: View {
    let summary: SaleSummary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.reference)
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                Text("\(ProductFormat.date(summary.occurredAt)) · \(methodText)")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(MoneyDisplay.rupiah(summary.total))
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                if summary.status == .voided {
                    Text("Batal")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LumaTheme.amber)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
        }
        .padding(12)
        .frame(minHeight: LumaTheme.minimumHitTarget + 12)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
        .contentShape(Rectangle())
    }

    private var methodText: String {
        summary.method?.displayName ?? "Tanpa pembayaran"
    }
}

/// Today's figures, shown the same way on Beranda (D04) and Penjualan (D20).
///
/// Both screens read `SalesHistoryModel.today`, which comes from one store
/// query, so the same fixture cannot produce two totals (RPT-01). Net item
/// revenue is before PPN; the Tunai and QRIS figures are the recorded payments,
/// PPN included, which is why they can add up to more than the item total.
///
/// Voids posted today are shown separately with the original reference, because
/// their money is already subtracted from the figures above.
struct SalesDayCard: View {
    /// `nil` until the first read finishes.
    let day: SalesDay?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Penjualan hari ini")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                Spacer(minLength: 0)
                if let day {
                    Text(Self.dayText(day.businessDate))
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.55))
                }
            }

            if let day {
                Text(MoneyDisplay.rupiah(day.netSales))
                    .font(LumaTheme.screenTitle.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                    .accessibilityIdentifier("summary-net")
                    .accessibilityLabel(
                        "Penjualan bersih sebelum PPN \(MoneyDisplay.rupiah(day.netSales))"
                    )

                Text("Sebelum PPN")
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.55))

                Rectangle()
                    .fill(LumaTheme.ink.opacity(0.12))
                    .frame(height: 1)

                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    metric("Tunai", day.cashTotal, identifier: "summary-cash")
                    metric("QRIS", day.qrisTotal, identifier: "summary-qris")
                }

                Text(transactionText(day.saleCount))
                    .font(LumaTheme.helper.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink.opacity(0.75))
                    .accessibilityIdentifier("summary-count")

                if day.isQuiet {
                    Text("Belum ada penjualan hari ini.")
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.55))
                } else if day.voidCount > 0 {
                    voidSection(day)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Memuat ringkasan…")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    private func metric(_ title: String, _ money: Money, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(LumaTheme.ink.opacity(0.55))
            Text(MoneyDisplay.rupiah(money))
                .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
                .accessibilityIdentifier(identifier)
                .accessibilityLabel("\(title) tercatat \(MoneyDisplay.rupiah(money))")
        }
    }

    /// The day's voids, apart from the figures above: count, money taken back,
    /// and the original sale so both events stay traceable.
    private func voidSection(_ day: SalesDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(
                "Dibatalkan hari ini: \(day.voidCount) transaksi · "
                    + MoneyDisplay.rupiah(day.voidedTotal)
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(LumaTheme.amber)
            .accessibilityIdentifier("summary-void")

            Text("Sudah dikurangkan dari angka di atas.")
                .font(.caption2)
                .foregroundStyle(LumaTheme.ink.opacity(0.55))

            ForEach(day.voids) { voided in
                Text("\(voided.reference) · transaksi \(Self.dayText(voided.saleBusinessDate))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }
        }
    }

    private func transactionText(_ count: Int) -> String {
        switch count {
        case 0: return "Belum ada transaksi selesai"
        case 1: return "1 transaksi selesai"
        default: return "\(count) transaksi selesai"
        }
    }

    /// `2026-12-01` reads as `1 Des 2026` without a formatter, so the card
    /// cannot drift with the device locale or time zone.
    static func dayText(_ businessDate: String) -> String {
        let parts = businessDate.split(separator: "-")
        guard parts.count == 3,
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month) else {
            return businessDate
        }
        let months = [
            "Jan", "Feb", "Mar", "Apr", "Mei", "Jun",
            "Jul", "Agu", "Sep", "Okt", "Nov", "Des"
        ]
        return "\(day) \(months[month - 1]) \(parts[0])"
    }
}
