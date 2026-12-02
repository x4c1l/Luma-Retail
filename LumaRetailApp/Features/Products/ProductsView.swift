import SwiftUI
import LumaStore

/// D06 Produk: product list, search by name or barcode, archived filter, and
/// the entry point to D07 and D08.
struct ProductsView: View {
    @ObservedObject var catalog: ProductCatalogModel
    let scanner: any BarcodeStore

    @State private var showCreate = false
    @State private var showScan = false
    @State private var scanPrefill: String?
    @State private var pendingCreateBarcode: String?
    @State private var reloadToken = 0
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if catalog.products.isEmpty {
                    emptyState
                } else {
                    productList
                }
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Produk")
            .navigationDestination(for: UUID.self) { productID in
                ProductDetailView(
                    catalog: catalog,
                    productID: productID,
                    scanner: scanner,
                    onChanged: { reloadToken += 1 }
                )
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        scanPrefill = nil
                        showCreate = true
                    } label: {
                        Label("Tambah produk", systemImage: "plus")
                    }
                    .accessibilityLabel("Tambah produk")
                    .accessibilityIdentifier("products-add")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    searchRow
                    filterBar
                }
            }
        }
        .task(id: "\(catalog.queryKey)|\(reloadToken)") {
            // Typing coalesces; a fresh list or a return from detail does not.
            if catalog.isSearching, !catalog.products.isEmpty {
                try? await Task.sleep(for: .milliseconds(200))
            }
            await catalog.refresh()
        }
        // Same lifecycle as D04 and D14: the catalogue's own "Tambah produk"
        // buttons must never inherit the code from a cancelled scan form.
        .sheet(isPresented: $showCreate, onDismiss: { scanPrefill = nil }) {
            ProductFormView(
                catalog: catalog,
                product: nil,
                scanner: scanner,
                prefillBarcode: scanPrefill
            ) { _ in
                scanPrefill = nil
                reloadToken += 1
            }
        }
        .sheet(isPresented: $showScan, onDismiss: openPendingCreate) {
            ScanView(
                store: scanner,
                mode: .lookup,
                onAddProduct: { code in
                    pendingCreateBarcode = code
                    showScan = false
                },
                onOpenProduct: { productID in
                    if !path.contains(productID) {
                        path.append(productID)
                    }
                },
                onCaptured: { _ in }
            )
        }
    }

    /// A scan that found no product opens D07 with the code filled in.
    private func openPendingCreate() {
        guard let code = pendingCreateBarcode else { return }
        pendingCreateBarcode = nil
        scanPrefill = code
        showCreate = true
    }

    /// D06: the scan lookup sits beside the search field, so one row covers
    /// both ways to find a product (Design Brief D06, "scan lookup dekat
    /// pencarian"). Clearing the text repaints the list through `queryKey`.
    private var searchRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(LumaTheme.ink.opacity(0.55))
                TextField("Cari nama atau barcode", text: $catalog.searchText)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .accessibilityIdentifier("products-search")
                if !catalog.searchText.isEmpty {
                    Button {
                        catalog.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(LumaTheme.ink.opacity(0.45))
                    }
                    .accessibilityLabel("Hapus pencarian")
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: LumaTheme.minimumHitTarget)
            .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))

            Button {
                showScan = true
            } label: {
                Label("Scan barcode", systemImage: "barcode.viewfinder")
                    .labelStyle(.iconOnly)
                    .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .accessibilityLabel("Scan barcode")
            .accessibilityIdentifier("products-scan")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var filterBar: some View {
        Picker("Tampilkan", selection: $catalog.filter) {
            ForEach(ProductCatalogModel.Filter.allCases) { filter in
                Text(filter.label).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(LumaTheme.paper)
        .accessibilityLabel("Saring produk")
    }

    private var productList: some View {
        List {
            if let errorMessage = catalog.errorMessage {
                errorRow(errorMessage)
            }
            ForEach(catalog.products) { product in
                NavigationLink(value: product.id) {
                    ProductRow(summary: product)
                }
                .accessibilityIdentifier("product-row-\(product.name)")
                .listRowBackground(LumaTheme.paper)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay {
            if catalog.isLoading, catalog.products.isEmpty {
                ProgressView()
            }
        }
        .refreshable { await catalog.refresh() }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if catalog.isLoading {
                ProgressView("Memuat produk…")
            } else if let errorMessage = catalog.errorMessage {
                Text("Produk gagal dimuat")
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)
                    .multilineTextAlignment(.center)
                Text(errorMessage)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)
                Button("Coba lagi") {
                    Task { await catalog.refresh() }
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .frame(minHeight: LumaTheme.minimumHitTarget)
            } else {
                Text(emptyTitle)
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)
                    .multilineTextAlignment(.center)
                Text(emptyMessage)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)
                if !catalog.isSearching && catalog.filter == .active {
                    Button {
                        showCreate = true
                    } label: {
                        Label("Tambah produk", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(LumaTheme.forest)
                    .accessibilityIdentifier("products-add-empty")
                    .padding(.top, 4)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        if catalog.isSearching {
            return "Produk tidak ditemukan"
        }
        switch catalog.filter {
        case .active: return "Belum ada produk"
        case .archived: return "Belum ada produk diarsipkan"
        case .all: return "Belum ada produk"
        }
    }

    private var emptyMessage: String {
        if catalog.isSearching {
            return "Coba kata kunci lain, atau periksa ejaan nama dan barcode."
        }
        switch catalog.filter {
        case .active:
            return "Tambahkan produk pertama supaya bisa langsung dijual."
        case .archived:
            return "Produk yang diarsipkan muncul di sini dan bisa dipulihkan."
        case .all:
            return "Tambahkan produk pertama supaya bisa langsung dijual."
        }
    }

    private func errorRow(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.amber)
            Spacer(minLength: 0)
            Button("Coba lagi") {
                Task { await catalog.refresh() }
            }
            .font(LumaTheme.helper)
        }
        .listRowBackground(LumaTheme.amber.opacity(0.1))
    }
}

/// One D06 row: name, price, stock and unit, with the negative stock flag.
private struct ProductRow: View {
    let summary: ProductSummary

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.name)
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)

                if let barcode = summary.barcode, !barcode.isEmpty {
                    Text(barcode)
                        .font(.caption.monospaced())
                        .foregroundStyle(LumaTheme.ink.opacity(0.55))
                }

                if !summary.isActive {
                    Text("Diarsipkan")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(LumaTheme.sage, in: Capsule())
                        .foregroundStyle(LumaTheme.forest)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(MoneyDisplay.rupiah(summary.sellingPrice))
                    .font(LumaTheme.body)
                    .foregroundStyle(LumaTheme.ink)
                Text(ProductFormat.stock(summary.balance, unit: summary.baseUnitLabel))
                    .font(LumaTheme.helper)
                    .foregroundStyle(
                        summary.balance.isNegative ? LumaTheme.amber : LumaTheme.ink.opacity(0.65)
                    )
                if summary.balance.isNegative {
                    Text("Stok minus")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LumaTheme.amber)
                        .accessibilityIdentifier("product-stock-negative")
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        // The negative marker must be readable without seeing the amber colour,
        // so the row's voice label names the balance and says "stok minus".
        .accessibilityLabel(rowLabel)
    }

    private var rowLabel: String {
        var parts = [
            summary.name,
            MoneyDisplay.rupiah(summary.sellingPrice),
            "stok \(ProductFormat.stock(summary.balance, unit: summary.baseUnitLabel))",
        ]
        if !summary.isActive {
            parts.append("diarsipkan")
        }
        if summary.balance.isNegative {
            parts.append("stok minus")
        }
        return parts.joined(separator: ", ")
    }
}
