import SwiftUI
import LumaDomain
import LumaStore

/// D04 Beranda: today's figures, the Jual Cepat primary action, the stock
/// warning and the newest transactions, in that order (UI/UX Design Brief §4,
/// Khazana hierarchy).
///
/// The stock warning sits between the quick actions and the activity (story
/// 4.3, STK-04): a compact D05 preview that opens the matching D08 product, and
/// "Lihat semua" for the full alert list. It reads from the same
/// `StockAlertModel` as D05, so resolving a balance clears both.
///
/// Beranda refreshes only what it shows (`SalesHistoryModel.loadHome` plus the
/// alert read). It never reads Penjualan's window, so choosing "Semua waktu" on
/// D20 cannot make this screen scan the whole history (Sentinel finding,
/// stage 3). The same `SalesHistoryModel.today` feeds both screens, so one
/// fixture cannot show two different totals (RPT-01).
struct HomeView: View {
    let storeName: String
    @ObservedObject var cart: CartModel
    @ObservedObject var sales: SalesHistoryModel
    @ObservedObject var alerts: StockAlertModel
    @ObservedObject var catalog: ProductCatalogModel
    let scanner: any BarcodeStore

    /// How many of the newest transactions Beranda lists. Penjualan has the
    /// full history.
    private let activityLimit = 5

    @State private var showCart = false
    @State private var showScan = false
    @State private var showCreateProduct = false
    @State private var showStockAlerts = false
    /// Barcode typed or scanned for a product that does not exist yet.
    @State private var pendingBarcode: String?
    /// True when the cashier asks to jump from D12 straight to D10.
    @State private var pendingOpenCart = false
    /// A recent transaction opened as its D17 receipt.
    @State private var selectedSale: SaleSummary?

    private var journeyStage: HomeJourneyBoard.Stage {
        HomeJourneyBoard.resolve(
            catalog: catalog.homeCatalogStatus,
            sales: sales.homeSalesStatus
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SalesDayCard(
                        day: sales.today,
                        errorMessage: sales.todayError,
                        retry: { Task { await sales.loadHome() } }
                    )
                    stageSection
                    StockAlertSection(alerts: alerts) { showStockAlerts = true }
                    recentActivity
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle(storeName)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    alertToolbarButton
                }
            }
            .navigationDestination(for: UUID.self) { productID in
                ProductDetailView(
                    catalog: catalog,
                    productID: productID,
                    scanner: scanner,
                    onChanged: {
                        Task { await refreshHome() }
                    }
                )
            }
            .refreshable { await refreshHome() }
            .onAppear {
                // A sale, void, product creation/archive, or stock write can
                // happen on another tab, so Beranda refreshes its own state
                // every time it comes back.
                Task { await refreshHome() }
            }
            .sheet(isPresented: $showCart, onDismiss: {
                // A completed checkout changes today's figures, the store's
                // active-shop stage, the list and the stock warning.
                Task { await refreshHome() }
            }) {
                CartView(model: cart, catalog: catalog, scanner: scanner)
            }
            .sheet(isPresented: $showScan, onDismiss: handleScanDismiss) {
                ScanView(
                    store: scanner,
                    mode: .sale,
                    cart: cart,
                    onAddProduct: { code in
                        pendingBarcode = code
                        showScan = false
                    },
                    onOpenProduct: { _ in },
                    onCaptured: { _ in },
                    onOpenCart: {
                        pendingOpenCart = true
                        showScan = false
                    }
                )
            }
            // Batal and Buang close D07 without onSaved, so the scanned code
            // is cleared here or it reopens the form on the next scan.
            .sheet(isPresented: $showCreateProduct, onDismiss: { pendingBarcode = nil }) {
                ProductFormView(
                    catalog: catalog,
                    product: nil,
                    scanner: scanner,
                    prefillBarcode: pendingBarcode
                ) { _ in
                    pendingBarcode = nil
                    Task {
                        await cart.load()
                        await catalog.refresh()
                        await refreshHome()
                    }
                }
            }
            .sheet(isPresented: $showStockAlerts, onDismiss: {
                // A restock, count, archive, or restore from D05/D08 updates
                // both the warning and active catalog readiness.
                Task { await refreshHome() }
            }) {
                StockAlertsView(alerts: alerts, catalog: catalog, scanner: scanner)
            }
            .sheet(item: $selectedSale, onDismiss: {
                Task { await refreshHome() }
            }) { summary in
                ReceiptView(
                    model: sales.receiptModel(for: summary),
                    onDone: { selectedSale = nil }
                )
            }
        }
    }

    /// Beranda's own refresh: persisted cart draft, active catalog readiness,
    /// today's figures, the newest transactions, and the stock warning.
    /// Loading `cart` here ensures relaunches with an open draft show the exact
    /// line count on D04 before opening D14, via the single shared `CartModel`.
    private func refreshHome() async {
        await cart.load()
        await catalog.loadHomeCatalogStatus()
        await sales.loadHome()
        await alerts.load()
    }

    /// After the scan sheet closes, route either to D14 (open cart) or D07
    /// (add unknown barcode).
    private func handleScanDismiss() {
        if pendingOpenCart {
            pendingOpenCart = false
            pendingBarcode = nil
            showCart = true
            return
        }
        guard pendingBarcode != nil else { return }
        showCreateProduct = true
    }

    private var alertToolbarButton: some View {
        Button {
            showStockAlerts = true
        } label: {
            Image(systemName: alerts.alertCount > 0 ? "bell.badge.fill" : "bell")
                .foregroundStyle(alerts.alertCount > 0 ? LumaTheme.amber : LumaTheme.ink)
        }
        .accessibilityLabel(
            alerts.alertCount > 0
                ? "Peringatan stok, \(alerts.alertCount) produk"
                : "Peringatan stok"
        )
        .accessibilityIdentifier("home-toolbar-alerts")
    }

    @ViewBuilder
    private var stageSection: some View {
        switch journeyStage {
        case .checking:
            HStack(spacing: 10) {
                ProgressView()
                Text("Memeriksa kesiapan toko…")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.65))
            }
            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget, alignment: .leading)
            .padding(16)
            .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                    .stroke(LumaTheme.ink.opacity(0.1))
            )
            .accessibilityIdentifier("home-readiness-loading")

        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .accessibilityIdentifier("home-readiness-error")

                Button("Coba lagi") {
                    Task { await refreshHome() }
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .accessibilityIdentifier("home-readiness-retry")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                    .stroke(LumaTheme.amber.opacity(0.35))
            )

        case .needsFirstProduct(let archivedCount):
            VStack(alignment: .leading, spacing: 12) {
                guidanceCard(
                    icon: "shippingbox.fill",
                    title: archivedCount > 0 ? "Katalog aktif masih kosong" : "Tambah produk pertama",
                    message: archivedCount > 0
                        ? "Ada \(archivedCount) produk di arsip dan belum ada produk aktif. Tambahkan produk baru atau pulihkan dari tab Produk."
                        : "Belum ada produk di toko ini. Tambahkan produk pertama sebelum mencatat penjualan.",
                    buttonTitle: "Tambah produk",
                    buttonIcon: "plus.circle.fill",
                    identifier: "home-add-product-primary"
                ) {
                    pendingBarcode = nil
                    showCreateProduct = true
                }
                compactQuickActions(includeAddProduct: false)
            }

        case .readyForFirstSale(let activeCount):
            VStack(alignment: .leading, spacing: 12) {
                guidanceCard(
                    icon: "sparkles",
                    title: "Siap catat penjualan pertama",
                    message: HomeJourneyBoard.firstSaleHelperText(
                        activeProductCount: activeCount,
                        cartLineCount: cart.lines.count
                    ),
                    buttonTitle: "Buat penjualan pertama",
                    buttonIcon: "cart.fill",
                    identifier: "home-first-sale"
                ) {
                    showCart = true
                }
                compactQuickActions(includeAddProduct: true)
            }

        case .activeShop:
            VStack(alignment: .leading, spacing: 12) {
                Button(action: { showCart = true }) {
                    Label("Jual Cepat", systemImage: "cart")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("home-quick-sale")

                compactQuickActions(includeAddProduct: true)
            }
        }
    }

    private func guidanceCard(
        icon: String,
        title: String,
        message: String,
        buttonTitle: String,
        buttonIcon: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(LumaTheme.forest)
                    .frame(width: 36, height: 36)
                    .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(LumaTheme.body.weight(.semibold))
                        .foregroundStyle(LumaTheme.ink)
                    Text(message)
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.75))
                }
            }

            Button(action: action) {
                Label(buttonTitle, systemImage: buttonIcon)
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
            .accessibilityIdentifier(identifier)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.forest.opacity(0.25))
        )
    }

    private func compactQuickActions(includeAddProduct: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Aksi cepat")
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 12) {
                Button(action: { showScan = true }) {
                    Label("Scan barcode", systemImage: "barcode.viewfinder")
                        .font(LumaTheme.helper.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("home-scan")

                if includeAddProduct {
                    Button {
                        pendingBarcode = nil
                        showCreateProduct = true
                    } label: {
                        Label("Tambah produk", systemImage: "plus")
                            .font(LumaTheme.helper.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
                    .accessibilityIdentifier("home-add-product")
                }
            }
        }
    }

    /// The newest transactions, whatever day they were recorded. Tapping one
    /// opens its stored receipt (D17), which stays read-only.
    private var recentActivity: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Aktivitas terbaru")
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)
                .accessibilityAddTraits(.isHeader)

            if let errorMessage = sales.errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                    Button("Coba lagi") {
                        Task { await sales.loadRecent() }
                    }
                    .buttonStyle(.bordered)
                    .tint(LumaTheme.forest)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
                    .accessibilityIdentifier("home-activity-retry")
                }
            } else if sales.summaries.isEmpty {
                Text(
                    sales.isLoading
                        ? "Memuat penjualan…"
                        : "Belum ada penjualan. Transaksi pertama akan muncul di sini."
                )
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
            } else {
                ForEach(sales.summaries.prefix(activityLimit)) { summary in
                    Button { selectedSale = summary } label: {
                        SaleRow(summary: summary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home-activity-row")
                }
            }
        }
    }
}
