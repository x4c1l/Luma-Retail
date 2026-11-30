import SwiftUI

/// D06 Produk placeholder with the required Tambah produk primary action.
/// Catalog, search and scan lookup arrive in later stories.
struct ProductsView: View {
    @State private var showComingSoon = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Belum ada produk")
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)

                Text("Tambahkan produk pertama supaya bisa langsung dijual.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)

                Button(action: { showComingSoon = true }) {
                    Label("Tambah produk", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Produk")
            .alert("Segera hadir", isPresented: $showComingSoon) {
                Button("Tutup", role: .cancel) {}
            } message: {
                Text("Alur ini masuk story berikutnya.")
            }
        }
    }
}
