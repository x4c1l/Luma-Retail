import SwiftUI
import LumaDomain
import LumaStore

/// D04 Beranda placeholder: today's summary card, the required Jual Cepat
/// primary action and quick actions. Real data and flows arrive in later
/// stories.
struct HomeView: View {
    let storeName: String
    let cart: CartModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore

    @State private var showCart = false
    @State private var showScan = false
    @State private var showCreateProduct = false
    /// Barcode typed or scanned for a product that does not exist yet.
    @State private var pendingBarcode: String?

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

                        Button(action: { showScan = true }) {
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
                CartView(model: cart, catalog: catalog, scanner: scanner)
            }
            .sheet(isPresented: $showScan, onDismiss: openPendingProductForm) {
                ScanView(
                    store: scanner,
                    mode: .sale,
                    cart: cart,
                    onAddProduct: { code in
                        pendingBarcode = code
                        showScan = false
                    },
                    onOpenProduct: { _ in },
                    onCaptured: { _ in }
                )
            }
            // Batal and Buang close D07 without onSaved, so the scanned code
            // is cleared here or it reopens the form on the next scan.
            .sheet(isPresented: $showCreateProduct, onDismiss: { pendingBarcode = nil }) {
                ProductFormView(
                    catalog: catalog,
                    product: nil,
                    scanner: scanner,
                    prefillBarcode: pendingBarcode
                ) { _ in
                    pendingBarcode = nil
                    Task { await cart.load() }
                }
            }
        }
    }

    /// After the scan sheet closes, a pending code opens D07 with the barcode
    /// already filled in.
    private func openPendingProductForm() {
        guard pendingBarcode != nil else { return }
        showCreateProduct = true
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
