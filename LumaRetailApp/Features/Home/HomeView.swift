import SwiftUI
import LumaDomain

/// D04 Beranda placeholder: today's summary card, the required Jual Cepat
/// primary action and quick actions. Real data and flows arrive in later
/// stories.
struct HomeView: View {
    let storeName: String
    let cart: CartModel

    @State private var showComingSoon = false
    @State private var showCart = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryCard

                    HStack(spacing: 12) {
                        Button(action: { showCart = true }) {
                            Label("Jual Cepat", systemImage: "cart")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LumaTheme.forest)

                        Button(action: { showComingSoon = true }) {
                            Label("Scan barcode", systemImage: "barcode.viewfinder")
                                .font(LumaTheme.helper)
                                .frame(minHeight: LumaTheme.minimumHitTarget)
                        }
                        .buttonStyle(.bordered)
                        .tint(LumaTheme.forest)
                    }

                    Text("Belum ada penjualan")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle(storeName)
            .sheet(isPresented: $showCart) {
                CartView(model: cart)
            }
            .alert("Segera hadir", isPresented: $showComingSoon) {
                Button("Tutup", role: .cancel) {}
            } message: {
                Text("Alur ini masuk story berikutnya.")
            }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Penjualan hari ini")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))

            Text(MoneyDisplay.rupiah(.zero))
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }
}
