import SwiftUI

/// D20 Penjualan placeholder with the required Jual Cepat primary action.
/// Report totals, period filter and history arrive in later stories.
struct SalesView: View {
    let cart: CartModel

    @State private var showCart = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Belum ada penjualan")
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)

                Text("Transaksi yang tersimpan akan muncul di sini.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)

                Button(action: { showCart = true }) {
                    Label("Jual Cepat", systemImage: "cart")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Penjualan")
            .sheet(isPresented: $showCart) {
                CartView(model: cart)
            }
        }
    }
}
