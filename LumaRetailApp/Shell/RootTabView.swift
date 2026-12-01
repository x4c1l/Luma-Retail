import SwiftUI
import LumaStore

/// Bottom tab shell per the UI/UX Design Brief §3:
/// Beranda, Produk, Penjualan, Pengaturan.
struct RootTabView: View {
    let storeName: String
    let catalog: ProductCatalogModel
    let cart: CartModel
    let salesHistory: SalesHistoryModel
    let scanner: any BarcodeStore
    let shopSettings: ShopSettingsModel

    @State private var selection: Int

    /// `initialTab` exists only for the DEBUG screenshot harness, which needs
    /// another tab selected on launch. The app itself always opens on Beranda.
    init(
        storeName: String,
        catalog: ProductCatalogModel,
        cart: CartModel,
        salesHistory: SalesHistoryModel,
        scanner: any BarcodeStore,
        shopSettings: ShopSettingsModel,
        initialTab: Int = 0
    ) {
        self.storeName = storeName
        self.catalog = catalog
        self.cart = cart
        self.salesHistory = salesHistory
        self.scanner = scanner
        self.shopSettings = shopSettings
        _selection = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $selection) {
            HomeView(storeName: storeName, cart: cart, catalog: catalog, scanner: scanner)
                .tabItem { Label("Beranda", systemImage: "house") }
                .tag(0)

            ProductsView(catalog: catalog, scanner: scanner)
                .tabItem { Label("Produk", systemImage: "shippingbox") }
                .tag(1)

            SalesView(cart: cart, sales: salesHistory, catalog: catalog, scanner: scanner)
                .tabItem { Label("Penjualan", systemImage: "chart.bar") }
                .tag(2)

            SettingsView(storeName: storeName, shopSettings: shopSettings)
                .tabItem { Label("Pengaturan", systemImage: "gearshape") }
                .tag(3)
        }
        .tint(LumaTheme.forest)
    }
}
