import SwiftUI

/// Bottom tab shell per the UI/UX Design Brief §3:
/// Beranda, Produk, Penjualan, Pengaturan.
struct RootTabView: View {
    let storeName: String
    let catalog: ProductCatalogModel
    let cart: CartModel
    let salesHistory: SalesHistoryModel

    var body: some View {
        TabView {
            HomeView(storeName: storeName, cart: cart)
                .tabItem { Label("Beranda", systemImage: "house") }

            ProductsView(catalog: catalog)
                .tabItem { Label("Produk", systemImage: "shippingbox") }

            SalesView(cart: cart, sales: salesHistory)
                .tabItem { Label("Penjualan", systemImage: "chart.bar") }

            SettingsView(storeName: storeName)
                .tabItem { Label("Pengaturan", systemImage: "gearshape") }
        }
        .tint(LumaTheme.forest)
    }
}
