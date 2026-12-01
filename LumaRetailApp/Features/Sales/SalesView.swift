import SwiftUI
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

/// One row of the Penjualan list: reference, time, total and tender.
private struct SaleRow: View {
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
