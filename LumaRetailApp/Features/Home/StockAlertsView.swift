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
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 22, weight: .medium))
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
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(LumaTheme.warning)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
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

/// D05 · Peringatan stok minus: Glacier Blue full screen inside the Beranda navigation
/// stack (keeping the floating capsule tab bar visible per Stitch) listing active
/// products below zero.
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
        // The first read happens here; a loaded board keeps its rows until
        // the owner retries or a stock write re-reads it.
        .task { await alerts.loadIfNeeded() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LumaTheme.navyInk)
                    .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                    .background(LumaTheme.surface, in: Circle())
                    .overlay(
                        Circle()
                            .stroke(LumaTheme.outlineVariant, lineWidth: 1)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Kembali ke Beranda")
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
                        .accessibilityIdentifier("stock-alert-row-\(product.name)")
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
                .font(.system(size: 18, weight: .medium))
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
            Image(systemName: "checkmark.circle")
                .font(.system(size: 22, weight: .medium))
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

    private var usesEggOutlineGlyph: Bool {
        summary.name.localizedCaseInsensitiveContains("telur")
    }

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

    @ViewBuilder
    private var categoryGlyph: some View {
        if usesEggOutlineGlyph {
            StockAlertEggOutlineGlyph()
                .fill(LumaTheme.warning, style: FillStyle(eoFill: true))
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: ProductFormat.symbolName(forProductNamed: summary.name, unit: summary.baseUnitLabel))
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(LumaTheme.warning)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            categoryGlyph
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
                    .padding(.vertical, 5)
                    .background(LumaTheme.warningContainer, in: Capsule())

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(summary.name), \(accessibilityShortageText)")
    }
}

/// Local outline glyph for the `egg` product category in D05 (`20x20` box, `960` UPM),
/// used because SF Symbols has no egg symbol.
///
/// Attribution & Modification Notice (Apache License, Version 2.0):
/// - Adapted from the `egg` glyph in Google Material Symbols Outlined
///   (`Material Symbols Outlined 24pt Regular`, Version 2.987, `960` units-per-em),
///   https://github.com/google/material-design-icons
/// - Copyright 2026 Google LLC.  All Rights Reserved.
/// - Licensed under the Apache License, Version 2.0; see `THIRD_PARTY_NOTICES.txt`
///   at the repository root (and bundled in `LumaRetailApp.app`) for the full license
///   text and third-party notice.
/// - Modification / SwiftUI conversion: converted from upstream TrueType quadratic
///   Bezier contours (`960x960` font units, `y`-up origin) into a native SwiftUI `Shape`
///   `Path` (`addQuadCurve`) scaled to `rect` with `(960 - y)` top-down inversion and
///   even-odd fill (`eoFill: true`) across the three non-degenerate subpaths (outer
///   contour, inner cutout, and inner bottom-left reflection arc), omitting the
///   zero-area variable-font anchor contour at `(480, 480)`.
private struct StockAlertEggOutlineGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 960
        let sy = rect.height / 960
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + (960 - y) * sy)
        }

        var path = Path()
        // Outer egg contour (x: 200..760 -> 11.67 pt, y: 120..840 -> 15.00 pt at 20x20)
        path.move(to: p(200, 400))
        path.addQuadCurve(to: p(225.5, 555), control: p(200, 477))
        path.addQuadCurve(to: p(291.5, 696.5), control: p(251, 633))
        path.addQuadCurve(to: p(382, 800), control: p(332, 760))
        path.addQuadCurve(to: p(480, 840), control: p(432, 840))
        path.addQuadCurve(to: p(578.5, 800), control: p(529, 840))
        path.addQuadCurve(to: p(668.5, 696.5), control: p(628, 760))
        path.addQuadCurve(to: p(734.5, 555), control: p(709, 633))
        path.addQuadCurve(to: p(760, 400), control: p(760, 477))
        path.addQuadCurve(to: p(678.5, 201.5), control: p(760, 283))
        path.addQuadCurve(to: p(480, 120), control: p(597, 120))
        path.addQuadCurve(to: p(281.5, 201.5), control: p(363, 120))
        path.addQuadCurve(to: p(200, 400), control: p(200, 283))
        path.closeSubpath()

        // Inner cutout contour (1.67 pt wall thickness at 20x20)
        path.move(to: p(680, 400))
        path.addQuadCurve(to: p(660.5, 520), control: p(680, 457))
        path.addQuadCurve(to: p(611.5, 636.5), control: p(641, 583))
        path.addQuadCurve(to: p(547, 725), control: p(582, 690))
        path.addQuadCurve(to: p(480.5, 760), control: p(512, 760))
        path.addQuadCurve(to: p(413.5, 725), control: p(449, 760))
        path.addQuadCurve(to: p(348.5, 636.5), control: p(378, 690))
        path.addQuadCurve(to: p(299.5, 520), control: p(319, 583))
        path.addQuadCurve(to: p(280, 400), control: p(280, 457))
        path.addQuadCurve(to: p(338.5, 258.5), control: p(280, 317))
        path.addQuadCurve(to: p(480, 200), control: p(397, 200))
        path.addQuadCurve(to: p(621.5, 258.5), control: p(563, 200))
        path.addQuadCurve(to: p(680, 400), control: p(680, 317))
        path.closeSubpath()

        // Inner bottom-left reflection highlight arc
        path.move(to: p(520, 240))
        path.addQuadCurve(to: p(548.5, 251.5), control: p(537, 240))
        path.addQuadCurve(to: p(560, 280), control: p(560, 263))
        path.addQuadCurve(to: p(548.5, 308.5), control: p(560, 297))
        path.addQuadCurve(to: p(520, 320), control: p(537, 320))
        path.addQuadCurve(to: p(435, 355), control: p(470, 320))
        path.addQuadCurve(to: p(400, 440), control: p(400, 390))
        path.addQuadCurve(to: p(388.5, 468.5), control: p(400, 457))
        path.addQuadCurve(to: p(360, 480), control: p(377, 480))
        path.addQuadCurve(to: p(331.5, 468.5), control: p(343, 480))
        path.addQuadCurve(to: p(320, 440), control: p(320, 457))
        path.addQuadCurve(to: p(378.5, 298.5), control: p(320, 357))
        path.addQuadCurve(to: p(520, 240), control: p(437, 240))
        path.closeSubpath()

        return path
    }
}
