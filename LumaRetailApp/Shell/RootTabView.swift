import SwiftUI

/// Bottom tab shell per the UI/UX Design Brief §3:
/// Beranda, Produk, Penjualan, Pengaturan.
struct RootTabView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Beranda", systemImage: "house") }

            ProductsView()
                .tabItem { Label("Produk", systemImage: "shippingbox") }

            SalesView()
                .tabItem { Label("Penjualan", systemImage: "chart.bar") }

            SettingsView()
                .tabItem { Label("Pengaturan", systemImage: "gearshape") }
        }
        .tint(LumaTheme.forest)
    }
}
