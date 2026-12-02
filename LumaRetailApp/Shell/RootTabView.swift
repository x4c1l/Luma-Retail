import SwiftUI
import LumaStore

/// The four destinations behind the global tab bar, plus the Scan action that
/// sits in the middle of it.
///
/// `scan` is not a destination: selecting it opens the camera and returns to
/// the tab the owner came from, so the tab order is Beranda, Produk, Scan,
/// Penjualan, Pengaturan (Patra, 2026-12-02, replacing Design Brief §3).
enum RootTab: Hashable, CaseIterable {
    case home
    case products
    case scan
    case sales
    case settings

    /// Destination for a tab tap, `nil` for the Scan action.
    var destination: RootTab? {
        self == .scan ? nil : self
    }
}

/// Bottom shell: Beranda, Produk, Scan, Penjualan, Pengaturan.
///
/// Scan opens the same D12 camera in `.sale` mode from every tab, bound to the
/// one active `CartModel`, so a barcode adds a unit no matter where the owner
/// starts. Closing the camera leaves the owner on the tab they opened it from.
struct RootTabView: View {
    let storeName: String
    let catalog: ProductCatalogModel
    let cart: CartModel
    let salesHistory: SalesHistoryModel
    let stockAlerts: StockAlertModel
    let scanner: any BarcodeStore
    let shopSettings: ShopSettingsModel
    let shopProfile: ShopProfileSettingsModel
    let receiptTemplate: ReceiptTemplateSettingsModel
    let printerManager: PrinterManager
    let backupRestore: BackupRestoreModel

    @State private var selection: RootTab
    /// The last real destination. Scan returns here, never to the empty tab.
    @State private var destination: RootTab
    @State private var showScan = false
    @State private var showCreateProduct = false
    @State private var showCart = false
    @State private var pendingOpenCart = false
    /// Barcode scanned for a product that does not exist yet.
    @State private var pendingBarcode: String?

    /// `initialTab` exists only for the DEBUG screenshot harness, which needs
    /// another tab selected on launch. The app itself always opens on Beranda.
    init(
        storeName: String,
        catalog: ProductCatalogModel,
        cart: CartModel,
        salesHistory: SalesHistoryModel,
        stockAlerts: StockAlertModel,
        scanner: any BarcodeStore,
        shopSettings: ShopSettingsModel,
        shopProfile: ShopProfileSettingsModel,
        receiptTemplate: ReceiptTemplateSettingsModel,
        printerManager: PrinterManager,
        backupRestore: BackupRestoreModel,
        initialTab: RootTab = .home
    ) {
        self.storeName = storeName
        self.catalog = catalog
        self.cart = cart
        self.salesHistory = salesHistory
        self.stockAlerts = stockAlerts
        self.scanner = scanner
        self.shopSettings = shopSettings
        self.shopProfile = shopProfile
        self.receiptTemplate = receiptTemplate
        self.printerManager = printerManager
        self.backupRestore = backupRestore
        _selection = State(initialValue: initialTab)
        _destination = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $selection) {
            HomeView(
                storeName: storeName,
                cart: cart,
                sales: salesHistory,
                alerts: stockAlerts,
                catalog: catalog,
                scanner: scanner
            )
                .tabItem { Label("Beranda", systemImage: "house") }
                .tag(RootTab.home)

            ProductsView(catalog: catalog, scanner: scanner)
                .tabItem { Label("Produk", systemImage: "shippingbox") }
                .tag(RootTab.products)

            // The Scan tab is an action, not a destination: the placeholder is
            // never shown because selecting it opens the camera and puts the
            // selection back on the tab the owner came from.
            Color.clear
                .tabItem { Label("Scan", systemImage: "barcode.viewfinder") }
                .tag(RootTab.scan)

            SalesView(cart: cart, sales: salesHistory, catalog: catalog, scanner: scanner)
                .tabItem { Label("Penjualan", systemImage: "chart.bar") }
                .tag(RootTab.sales)

            SettingsView(
                storeName: storeName,
                shopSettings: shopSettings,
                shopProfile: shopProfile,
                receiptTemplate: receiptTemplate,
                printerManager: printerManager,
                backupRestore: backupRestore
            )
                .tabItem { Label("Pengaturan", systemImage: "gearshape") }
                .tag(RootTab.settings)
        }
        .environmentObject(printerManager)
        .tint(LumaTheme.forest)
        .onChange(of: selection) { _, selected in
            guard let next = selected.destination else {
                // Scan: go back to the tab the owner came from and open the
                // camera over it. The tab bar never keeps Scan selected, so a
                // cancel needs no state repair.
                selection = destination
                if !showScan {
                    showScan = true
                }
                return
            }
            destination = next
        }
        .fullScreenCover(isPresented: $showScan, onDismiss: handleScanDismiss) {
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
        .sheet(isPresented: $showCart, onDismiss: {
            Task {
                await catalog.loadHomeCatalogStatus()
                await salesHistory.loadHome()
                await stockAlerts.load()
            }
        }) {
            CartView(model: cart, catalog: catalog, scanner: scanner)
        }
        // The scanned code is spent on the form this dismissal asked for.
        // Batal and Buang close D07 without calling onSaved, so clearing it
        // there alone left a stale code that reopened D07 on the next scan.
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
                    await catalog.loadHomeCatalogStatus()
                    await salesHistory.loadHome()
                    await stockAlerts.load()
                }
            }
        }
    }

    /// After the camera closes, either open D07 with a prefilled unknown
    /// barcode or open the active cart if the owner tapped Buka keranjang.
    private func handleScanDismiss() {
        if pendingBarcode != nil {
            pendingOpenCart = false
            showCreateProduct = true
            return
        }
        if pendingOpenCart {
            pendingOpenCart = false
            showCart = true
        }
    }
}
