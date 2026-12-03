import SwiftUI
import LumaDomain
import LumaStore

/// D04 Beranda's stock warning: compact Glacier Blue alert banner matching Stitch
/// (`d04_beranda/code.html:166-178`) while distinguishing loading, failure, and
/// healthy states (story 4.3, STK-04).
struct StockAlertSection: View {
    @ObservedObject var alerts: StockAlertModel
    /// D05 opens as a sheet from the banner or "Lihat semua".
    let onOpenAll: () -> Void

    var body: some View {
        content
            .accessibilityIdentifier("home-stock-alerts")
    }

    @ViewBuilder
    private var content: some View {
        switch alerts.phase {
        case .idle, .loading:
            HStack(spacing: 10) {
                ProgressView()
                    .tint(LumaTheme.primary)
                Text("Memeriksa stok…")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget, alignment: .leading)
            .padding(LumaTheme.gutterMD)
            .glacierCard()

        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.warning)
                    .accessibilityIdentifier("home-stock-alerts-error")

                Button("Coba lagi") {
                    Task { await alerts.load() }
                }
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.primary)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .accessibilityIdentifier("home-stock-alerts-retry")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(LumaTheme.gutterMD)
            .glacierCard(
                background: LumaTheme.warningContainer,
                borderColor: LumaTheme.warning.opacity(0.25),
                radius: LumaTheme.radiusXL
            )

        case .loaded:
            if alerts.products.isEmpty {
                StockAlertHealthyCard()
                    .accessibilityIdentifier("home-stock-alerts-healthy")
            } else {
                Button(action: onOpenAll) {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LumaTheme.warning)
                            .frame(width: 40, height: 40)
                            .background(LumaTheme.warning.opacity(0.15), in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Stok minus (\(alerts.alertCount) produk)")
                                .font(LumaTheme.titleMD)
                                .foregroundStyle(LumaTheme.onWarningContainer)
                                .accessibilityIdentifier("home-stock-alerts-count")

                            Text("\(previewProductSummary) · Cek stok")
                                .font(LumaTheme.labelSM)
                                .foregroundStyle(LumaTheme.onWarningContainer.opacity(0.88))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(LumaTheme.warning)
                            .accessibilityHidden(true)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glacierCard(
                        background: LumaTheme.warningContainer,
                        borderColor: LumaTheme.warning.opacity(0.18),
                        radius: LumaTheme.radiusXL
                    )
                    .contentShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stok minus \(alerts.alertCount) produk, \(previewProductSummary). Ketuk untuk cek stok.")
                .accessibilityIdentifier("home-stock-alerts-all")
            }
        }
    }

    private var previewProductSummary: String {
        let names = alerts.products.prefix(2).map(\.name)
        if names.isEmpty { return "Perlu cek stok" }
        let base = names.joined(separator: " & ")
        if alerts.products.count > 2 {
            return "\(base) +\(alerts.products.count - 2)"
        }
        return base
    }
}

/// D05 · Peringatan stok minus: Glacier Blue full list of active products below zero.
///
/// Each row opens its D08 detail, so a restock or a count is one tap away. The
/// detail calls back after the write, and this list re-reads, so the resolved
/// product leaves the list before the owner returns to it.
struct StockAlertsView: View {
    @ObservedObject var alerts: StockAlertModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                    header

                    content
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, 12)
                .padding(.bottom, LumaTheme.gutterLG)
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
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

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LumaTheme.navyInk)
                    .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                    .glacierCard(background: LumaTheme.surface, borderColor: LumaTheme.outlineVariant, radius: 22)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tutup")
            .accessibilityIdentifier("stock-alerts-close")

            VStack(alignment: .leading, spacing: 2) {
                Text("Peringatan stok minus")
                    .font(LumaTheme.headlineMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .accessibilityAddTraits(.isHeader)

                Text(subtitleText)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }

            Spacer()
        }
    }

    private var subtitleText: String {
        switch alerts.phase {
        case .idle, .loading:
            return "Memeriksa saldo stok…"
        case .failed:
            return "Gagal memuat daftar peringatan"
        case .loaded:
            if alerts.alertCount > 0 {
                return "\(alerts.alertCount) produk perlu dicek atau ditambah stok"
            }
            return "Semua produk aktif terkendali"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch alerts.phase {
        case .idle, .loading:
            HStack(spacing: 10) {
                ProgressView()
                    .tint(LumaTheme.primary)
                Text("Memeriksa stok…")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .glacierCard(radius: LumaTheme.radiusXL)

        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.warning)
                    .accessibilityIdentifier("stock-alerts-error")

                Button("Coba lagi") {
                    Task { await alerts.load() }
                }
                .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
                .accessibilityIdentifier("stock-alerts-retry")
            }
            .padding(LumaTheme.gutterMD)
            .glacierCard(
                background: LumaTheme.warningContainer,
                borderColor: LumaTheme.warning.opacity(0.25),
                radius: LumaTheme.radiusXL
            )

        case .loaded:
            if alerts.products.isEmpty {
                StockAlertHealthyCard()
                    .accessibilityIdentifier("stock-alerts-healthy")
            } else {
                infoBanner

                VStack(spacing: 0) {
                    ForEach(Array(alerts.products.enumerated()), id: \.element.id) { index, product in
                        if index > 0 {
                            Rectangle()
                                .fill(LumaTheme.outlineVariant)
                                .frame(height: 1)
                        }
                        NavigationLink(value: product.id) {
                            StockAlertRow(summary: product)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("stock-alert-row")
                    }
                }
                .glacierCard(background: LumaTheme.surface, borderColor: LumaTheme.outlineVariant, radius: LumaTheme.radiusXL)
                .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
            }
        }
    }

    private var infoBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "info.circle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LumaTheme.warning)
                .frame(width: 40, height: 40)
                .background(LumaTheme.warning.opacity(0.15), in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                .accessibilityHidden(true)

            Text("Stok minus tidak menghalangi kasir berjualan. Sesuaikan stok setelah barang datang atau dihitung ulang.")
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onWarningContainer)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("stock-alerts-statement")
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.warningContainer,
            borderColor: LumaTheme.warning.opacity(0.18),
            radius: LumaTheme.radiusXL
        )
    }
}

/// The one "everything is fine" card, shared by D04 and D05 so both screens say
/// the same thing.
private struct StockAlertHealthyCard: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(LumaTheme.success)
                .frame(width: 40, height: 40)
                .background(LumaTheme.successContainer, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Stok terkendali")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                Text("Semua produk aktif punya saldo nol atau lebih.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glacierCard(background: LumaTheme.surface, borderColor: LumaTheme.outlineVariant, radius: LumaTheme.radiusXL)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Stok terkendali. Semua produk aktif punya saldo nol atau lebih.")
    }
}

/// One product below zero in D05 list: icon, name, unit price, negative stock pill badge, and chevron.
struct StockAlertRow: View {
    let summary: ProductSummary

    private var negativeBadgeText: String {
        guard summary.balance.isNegative else {
            return ProductFormat.stock(summary.balance, unit: summary.baseUnitLabel)
        }
        let short = Quantity(thousandths: -summary.balance.thousandths)
        return "-\(short.displayText) \(summary.baseUnitLabel)"
    }

    private var accessibilityShortageText: String {
        guard summary.balance.isNegative else {
            return "Stok \(ProductFormat.stock(summary.balance, unit: summary.baseUnitLabel))"
        }
        let short = Quantity(thousandths: -summary.balance.thousandths)
        return "Kurang \(short.displayText) \(summary.baseUnitLabel)"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LumaTheme.warning)
                .frame(width: 40, height: 40)
                .background(LumaTheme.warningContainer, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.name)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                Text("\(MoneyDisplay.rupiah(summary.sellingPrice)) / \(summary.baseUnitLabel)")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .monospacedDigit()
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Text(negativeBadgeText)
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onWarningContainer)
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(LumaTheme.warningContainer, in: Capsule())

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 68)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(summary.name), \(accessibilityShortageText)")
    }
}
