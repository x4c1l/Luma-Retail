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

/// Bottom shell: floating Glacier Blue capsule tab bar (Beranda, Produk, raised Scan
/// circle, Penjualan, Pengaturan).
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

    /// Active tab destination.
    @State private var destination: RootTab
    private let initialShowStockAlerts: Bool
    private let initialProductID: UUID?
    private let timeZoneIdentifier: String?
    @State private var showScan = false
    @State private var showCreateProduct = false
    @State private var showCart = false
    @State private var pendingOpenCart = false
    /// Barcode scanned for a product that does not exist yet.
    @State private var pendingBarcode: String?

    /// `initialTab` and `initialShowStockAlerts` exist only for the DEBUG
    /// screenshot harness. The app itself always opens on Beranda.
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
        initialTab: RootTab = .home,
        initialShowStockAlerts: Bool = false,
        initialProductID: UUID? = nil,
        timeZoneIdentifier: String? = nil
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
        _destination = State(initialValue: initialTab.destination ?? .home)
        self.initialShowStockAlerts = initialShowStockAlerts
        self.initialProductID = initialProductID
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    var body: some View {
        TabView(selection: $destination) {
            HomeView(
                storeName: storeName,
                cart: cart,
                sales: salesHistory,
                alerts: stockAlerts,
                catalog: catalog,
                scanner: scanner,
                initialShowStockAlerts: initialShowStockAlerts,
                timeZoneIdentifier: timeZoneIdentifier
            )
            .toolbar(.hidden, for: .tabBar)
            .tag(RootTab.home)

            ProductsView(
                storeName: storeName,
                catalog: catalog,
                scanner: scanner,
                initialProductID: initialProductID
            )
            .toolbar(.hidden, for: .tabBar)
            .tag(RootTab.products)

            SalesView(cart: cart, sales: salesHistory, catalog: catalog, scanner: scanner)
                .toolbar(.hidden, for: .tabBar)
                .tag(RootTab.sales)

            SettingsView(
                storeName: storeName,
                shopSettings: shopSettings,
                shopProfile: shopProfile,
                receiptTemplate: receiptTemplate,
                printerManager: printerManager,
                backupRestore: backupRestore
            )
            .toolbar(.hidden, for: .tabBar)
            .tag(RootTab.settings)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FloatingCapsuleTabBar(
                selection: $destination,
                onScan: {
                    if !showScan {
                        showScan = true
                    }
                }
            )
        }
        .environmentObject(printerManager)
        .tint(LumaTheme.primary)
        .onChange(of: destination) { _, newTab in
            switch newTab {
            case .products:
                Task { await catalog.refresh() }
            case .home:
                Task {
                    await catalog.loadHomeCatalogStatus()
                    await salesHistory.loadHome()
                    await stockAlerts.load()
                }
            case .sales:
                Task { await salesHistory.load() }
            case .settings, .scan:
                break
            }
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
            let currentTab = destination
            Task {
                await catalog.refresh()
                await catalog.loadHomeCatalogStatus()
                await salesHistory.loadHome()
                if currentTab == .sales {
                    await salesHistory.load()
                }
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
                    await catalog.refresh()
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

/// Glacier Blue floating capsule tab bar matched to Stitch (`d04_beranda/code.html:324-349`).
/// Preserves native `.isTabBar` and `.isSelected` accessibility semantics for VoiceOver & XCTest.
private struct FloatingCapsuleTabBar: View {
    @Binding var selection: RootTab
    let onScan: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.home, title: "Beranda", icon: "house", activeIcon: "house.fill", id: "tab-home")
            tabButton(.products, title: "Produk", icon: "shippingbox", activeIcon: "shippingbox.fill", id: "tab-products")
            scanButton
            tabButton(.sales, title: "Penjualan", icon: "doc.text", activeIcon: "doc.text.fill", id: "tab-sales")
            tabButton(.settings, title: "Pengaturan", icon: "gearshape", activeIcon: "gearshape.fill", id: "tab-settings")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(LumaTheme.surface)
                .shadow(color: LumaTheme.navyInk.opacity(0.08), radius: 12, x: 0, y: 4)
        )
        .overlay(
            Capsule()
                .stroke(LumaTheme.outlineVariant, lineWidth: 1)
        )
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .accessibilityLabel("Navigasi utama")
    }

    private func tabButton(
        _ tab: RootTab,
        title: String,
        icon: String,
        activeIcon: String,
        id: String
    ) -> some View {
        let isSelected = selection == tab
        return Button {
            selection = tab
        } label: {
            VStack(spacing: 2) {
                Image(systemName: isSelected ? activeIcon : icon)
                    .font(.system(size: 22, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? LumaTheme.glacierActive : LumaTheme.onSurfaceVariant)
                Text(title)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(isSelected ? LumaTheme.primary : LumaTheme.onSurfaceVariant)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    /// Symmetrically centered 56×56 Scan button with 4 pt outer `#EAF6FF` ring
    /// (`64×64` total) matching Stitch `w-14 h-14 -my-3 ring-4 ring-background`:
    /// symmetric `-10 pt` vertical padding keeps the capsule row at 44 pt (`56 pt`
    /// total capsule height) while keeping the full 64×64 circular tap area.
    private var scanButton: some View {
        Button(action: onScan) {
            ZStack {
                Circle()
                    .fill(LumaTheme.background)
                    .frame(width: 64, height: 64)
                    .shadow(color: LumaTheme.navyInk.opacity(0.14), radius: 8, x: 0, y: 3)

                Circle()
                    .fill(LumaTheme.primary)
                    .frame(width: 56, height: 56)

                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(LumaTheme.onPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -10)
        .accessibilityLabel("Scan barcode")
        .accessibilityIdentifier("tab-scan")
    }
}
