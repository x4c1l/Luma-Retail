import SwiftUI
import LumaDomain
import LumaStore

/// D04 Beranda's stock warning: the compact preview of D05, placed between the
/// quick actions and the newest activity (story 4.3, STK-04).
///
/// It shows up to three products below zero, each opening its D08 detail, and
/// "Lihat semua" opens the full D05 list. The three states the owner can tell
/// apart: still checking, the read failed (with a retry), and the only state
/// that says "Stok terkendali".
struct StockAlertSection: View {
    @ObservedObject var alerts: StockAlertModel
    /// D05 opens as a sheet from "Lihat semua".
    let onOpenAll: () -> Void

    /// Beranda previews a few; D05 lists every affected product.
    private let previewLimit = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
        .accessibilityIdentifier("home-stock-alerts")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Peringatan stok")
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            if alerts.alertCount > 0 {
                Text("\(alerts.alertCount) produk")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LumaTheme.amber)
                    .accessibilityIdentifier("home-stock-alerts-count")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch alerts.phase {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("Memeriksa stok…")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }
            .frame(minHeight: LumaTheme.minimumHitTarget)

        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .accessibilityIdentifier("home-stock-alerts-error")
                Button("Coba lagi") {
                    Task { await alerts.load() }
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .accessibilityIdentifier("home-stock-alerts-retry")
            }

        case .loaded:
            if alerts.products.isEmpty {
                StockAlertHealthyCard()
                    .accessibilityIdentifier("home-stock-alerts-healthy")
            } else {
                ForEach(alerts.products.prefix(previewLimit)) { product in
                    NavigationLink(value: product.id) {
                        StockAlertRow(summary: product)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home-stock-alert-row")
                }

                // Always reachable with at least one alert: D05 also carries the
                // retry state and the full list, not only the truncated rows.
                Button {
                    onOpenAll()
                } label: {
                    Text("Lihat semua")
                        .font(LumaTheme.helper.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("home-stock-alerts-all")
            }
        }
    }
}

/// D05 Peringatan stok: the full list of active products below zero.
///
/// Each row opens its D08 detail, so a restock or a count is one tap away. The
/// detail calls back after the write, and this list re-reads, so the resolved
/// product leaves the list before the owner returns to it. Empty is "Stok
/// terkendali"; a failed read is its own message with a retry.
struct StockAlertsView: View {
    @ObservedObject var alerts: StockAlertModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Peringatan stok")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                        .accessibilityIdentifier("stock-alerts-close")
                }
            }
            .navigationDestination(for: UUID.self) { productID in
                ProductDetailView(
                    catalog: catalog,
                    productID: productID,
                    scanner: scanner,
                    onChanged: { Task { await alerts.load() } }
                )
            }
            // The first read happens here; a loaded board keeps its rows until
            // the owner retries or a stock write re-reads it.
            .task { await alerts.loadIfNeeded() }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var content: some View {
        switch alerts.phase {
        case .idle, .loading:
            ProgressView("Memeriksa stok…")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)

        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .accessibilityIdentifier("stock-alerts-error")
                Button("Coba lagi") {
                    Task { await alerts.load() }
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .accessibilityIdentifier("stock-alerts-retry")
            }

        case .loaded:
            if alerts.products.isEmpty {
                StockAlertHealthyCard()
                    .accessibilityIdentifier("stock-alerts-healthy")
            } else {
                Text(
                    "\(alerts.alertCount) produk aktif punya saldo minus. "
                        + "Buka produknya untuk menerima stok atau mengoreksi hitungan."
                )
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
                .accessibilityIdentifier("stock-alerts-statement")

                ForEach(alerts.products) { product in
                    NavigationLink(value: product.id) {
                        StockAlertRow(summary: product)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("stock-alert-row")
                }
            }
        }
    }
}

/// The one "everything is fine" card, shared by D04 and D05 so both screens say
/// the same thing.
private struct StockAlertHealthyCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(LumaTheme.forest)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Stok terkendali")
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                Text("Semua produk aktif punya saldo nol atau lebih.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.65))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Stok terkendali. Semua produk aktif punya saldo nol atau lebih.")
    }
}

/// One product below zero: its name and how much the recorded balance is short,
/// in the base unit the balance is stored in.
struct StockAlertRow: View {
    let summary: ProductSummary

    /// The balance is negative by construction, so the row reads "Kurang 2
    /// bungkus" instead of "-2 bungkus".
    private var shortageText: String {
        guard summary.balance.isNegative else {
            return "Stok \(ProductFormat.stock(summary.balance, unit: summary.baseUnitLabel))"
        }
        let short = Quantity(thousandths: -summary.balance.thousandths)
        return "Kurang \(short.displayText) \(summary.baseUnitLabel)"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.name)
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                Text(shortageText)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
                .accessibilityHidden(true)
        }
        .padding(12)
        .frame(minHeight: LumaTheme.minimumHitTarget + 12)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.amber.opacity(0.35))
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(summary.name), \(shortageText)")
    }
}
