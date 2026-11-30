import SwiftUI

/// D20 Penjualan placeholder with the required Jual Cepat primary action.
/// Report totals, period filter and history arrive in later stories.
struct SalesView: View {
    @State private var showComingSoon = false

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

                Button(action: { showComingSoon = true }) {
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
            .alert("Segera hadir", isPresented: $showComingSoon) {
                Button("Tutup", role: .cancel) {}
            } message: {
                Text("Alur ini masuk story berikutnya.")
            }
        }
    }
}
