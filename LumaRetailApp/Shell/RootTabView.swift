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

    var body: some View {
        TabView {
            HomeView(storeName: storeName, cart: cart, catalog: catalog, scanner: scanner)
                .tabItem { Label("Beranda", systemImage: "house") }

            ProductsView(catalog: catalog, scanner: scanner)
                .tabItem { Label("Produk", systemImage: "shippingbox") }

            SalesView(cart: cart, sales: salesHistory, catalog: catalog, scanner: scanner)
                .tabItem { Label("Penjualan", systemImage: "chart.bar") }

            SettingsView(storeName: storeName, shopSettings: shopSettings)
                .tabItem { Label("Pengaturan", systemImage: "gearshape") }
        }
        .tint(LumaTheme.forest)
    }
}
