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
    let cart: CartModel
    @ObservedObject var sales: SalesHistoryModel
    @ObservedObject var alerts: StockAlertModel
    let catalog: ProductCatalogModel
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SalesDayCard(
                        day: sales.today,
                        errorMessage: sales.todayError,
                        retry: { Task { await sales.loadToday() } }
                    )
                    quickActions
                    StockAlertSection(alerts: alerts) { showStockAlerts = true }
                    recentActivity
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle(storeName)
            .navigationDestination(for: UUID.self) { productID in
                ProductDetailView(
                    catalog: catalog,
                    productID: productID,
                    scanner: scanner,
                    onChanged: { Task { await alerts.load() } }
                )
            }
            .refreshable { await refreshHome() }
            .onAppear {
                // A sale or a void can happen on another tab, and a stock write
                // can resolve an alert, so Beranda reads its own data again
                // every time it comes back.
                Task { await refreshHome() }
            }
            .sheet(isPresented: $showCart, onDismiss: {
                // A completed checkout changes today's figures, the list and,
                // when stock ran out, the warning.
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
                    Task { await cart.load() }
                    Task { await refreshHome() }
                }
            }
            .sheet(isPresented: $showStockAlerts, onDismiss: {
                // A restock or a count posted from D05 changes the warning.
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

    /// Beranda's own refresh: today's figures, the newest transactions and the
    /// stock warning. The D20 window is not read here.
    private func refreshHome() async {
        await sales.loadHome()
        await alerts.load()
    }

    /// After the scan sheet closes, route either to D10 (open cart) or D07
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

    private var quickActions: some View {
        HStack(spacing: 12) {
            Button(action: { showCart = true }) {
                Label("Jual Cepat", systemImage: "cart")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
            .accessibilityIdentifier("home-quick-sale")

            Button(action: { showScan = true }) {
                Label("Scan barcode", systemImage: "barcode.viewfinder")
                    .font(LumaTheme.helper)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .accessibilityIdentifier("home-scan")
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
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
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
