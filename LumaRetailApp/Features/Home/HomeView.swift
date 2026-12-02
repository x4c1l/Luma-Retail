import SwiftUI
import LumaDomain
import LumaStore

/// D04 Beranda: today's figures, the Jual Cepat primary action, and the newest
/// transactions, in that order (UI/UX Design Brief §4, Khazana hierarchy).
///
/// The stock alert (D05) belongs to story 4.3 and is not faked here, so the
/// space between the actions and the activity is simply empty until then.
/// The same `SalesHistoryModel.today` feeds Penjualan, so one fixture shows one
/// set of totals on both screens (RPT-01).
struct HomeView: View {
    let storeName: String
    let cart: CartModel
    @ObservedObject var sales: SalesHistoryModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore

    /// How many of the newest transactions Beranda lists. Penjualan has the
    /// full history.
    private let activityLimit = 5

    @State private var showCart = false
    @State private var showScan = false
    @State private var showCreateProduct = false
    /// Barcode typed or scanned for a product that does not exist yet.
    @State private var pendingBarcode: String?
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
                    recentActivity
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle(storeName)
            .refreshable { await sales.load() }
            .onAppear {
                // A sale or a void can happen on another tab, so Beranda reads
                // the day again every time it comes back.
                Task { await sales.load() }
            }
            .sheet(isPresented: $showCart, onDismiss: {
                // A completed checkout changes today's figures and the list.
                Task { await sales.load() }
            }) {
                CartView(model: cart, catalog: catalog, scanner: scanner)
            }
            .sheet(isPresented: $showScan, onDismiss: openPendingProductForm) {
                ScanView(
                    store: scanner,
                    mode: .sale,
                    cart: cart,
                    onAddProduct: { code in
                        pendingBarcode = code
                        showScan = false
                    },
                    onOpenProduct: { _ in },
                    onCaptured: { _ in }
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
                }
            }
            .sheet(item: $selectedSale, onDismiss: {
                Task { await sales.load() }
            }) { summary in
                ReceiptView(
                    model: sales.receiptModel(for: summary),
                    onDone: { selectedSale = nil }
                )
            }
        }
    }

    /// After the scan sheet closes, a pending code opens D07 with the barcode
    /// already filled in.
    private func openPendingProductForm() {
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
