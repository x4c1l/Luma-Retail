import SwiftUI
import LumaStore

/// D06 Produk: Glacier Blue product catalog with header/Tambah CTA, search + scan
/// lookup, Aktif / Stok minus / Arsip filter chips, and single-card product list.
struct ProductsView: View {
    let storeName: String
    @ObservedObject var catalog: ProductCatalogModel
    let scanner: any BarcodeStore
    private let initialProductID: UUID?

    @State private var showCreate = false
    @State private var showScan = false
    @State private var scanPrefill: String?
    @State private var pendingCreateBarcode: String?
    @State private var reloadToken = 0
    @State private var path: [UUID]
    @FocusState private var searchFocused: Bool

    init(
        storeName: String = "Toko",
        catalog: ProductCatalogModel,
        scanner: any BarcodeStore,
        initialProductID: UUID? = nil
    ) {
        self.storeName = storeName
        self.catalog = catalog
        self.scanner = scanner
        self.initialProductID = initialProductID
        _path = State(initialValue: initialProductID.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    searchRow
                    filterBar

                    if let errorMessage = catalog.errorMessage, !catalog.products.isEmpty {
                        errorBanner(errorMessage)
                    }

                    if catalog.products.isEmpty {
                        emptyState
                    } else {
                        productListCard
                    }
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, 10)
                .padding(.bottom, LumaTheme.gutterLG)
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await catalog.refresh() }
            .navigationDestination(for: UUID.self) { productID in
                ProductDetailView(
                    catalog: catalog,
                    productID: productID,
                    scanner: scanner,
                    onChanged: { reloadToken += 1 }
                )
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Selesai") { searchFocused = false }
                        .tint(LumaTheme.primary)
                }
            }
        }
        .onChange(of: path) { oldPath, newPath in
            if !oldPath.isEmpty && newPath.isEmpty {
                reloadToken += 1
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

    // MARK: - Header (`d06_produk/code.html:108-123`)

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Produk")
                    .lumaHeadlineLG()
                    .foregroundStyle(LumaTheme.navyInk)
                    .accessibilityAddTraits(.isHeader)

                Text("\(storeName) · \(catalog.totalProductCount) barang")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .monospacedDigit()
            }

            Spacer(minLength: 8)

            Button {
                searchFocused = false
                scanPrefill = nil
                showCreate = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Tambah")
                        .font(LumaTheme.labelMD)
                }
                .foregroundStyle(LumaTheme.onPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .background(LumaTheme.primary, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tambah produk")
            .accessibilityIdentifier("products-add")
        }
    }

    // MARK: - Search + Scan (`d06_produk/code.html:126-135`)

    private var searchRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .accessibilityHidden(true)

                TextField("Cari nama atau kode produk", text: $catalog.searchText)
                    .focused($searchFocused)
                    .textFieldStyle(.plain)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { searchFocused = false }
                    .accessibilityIdentifier("products-search")

                if !catalog.searchText.isEmpty {
                    Button {
                        catalog.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(LumaTheme.onSurfaceVariant.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hapus pencarian")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .glacierCard(
                background: LumaTheme.surface,
                borderColor: searchFocused ? LumaTheme.glacierActive : LumaTheme.outline,
                lineWidth: searchFocused ? 1.5 : 1,
                radius: LumaTheme.radiusLG
            )

            Button {
                searchFocused = false
                showScan = true
            } label: {
                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 48, height: 48)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: LumaTheme.outlineVariant,
                        radius: LumaTheme.radiusLG
                    )
                    .contentShape(RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scan barcode")
            .accessibilityIdentifier("products-scan")
        }
    }

    // MARK: - Filter Pills (`d06_produk/code.html:137-148`)

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ProductCatalogModel.Filter.allCases) { filter in
                    let isSelected = catalog.filter == filter
                    Button {
                        searchFocused = false
                        catalog.filter = filter
                    } label: {
                        Text("\(filter.label) (\(catalog.count(for: filter)))")
                            .font(LumaTheme.labelMD)
                            .monospacedDigit()
                            .foregroundStyle(
                                isSelected ? LumaTheme.onPrimaryContainer : LumaTheme.onSurfaceVariant
                            )
                            .padding(.horizontal, 16)
                            .frame(minHeight: 40)
                            .background(
                                Capsule()
                                    .fill(isSelected ? LumaTheme.primaryContainer : LumaTheme.surface)
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected ? Color.clear : LumaTheme.outlineVariant,
                                        lineWidth: 1
                                    )
                            )
                            .frame(minHeight: LumaTheme.minimumHitTarget)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("products-filter-\(filter.rawValue)")
                }
            }
        }
        .accessibilityLabel("Filter produk")
    }

    // MARK: - Product List Card (`d06_produk/code.html:150-265`)

    private var productListCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(catalog.products.enumerated()), id: \.element.id) { index, product in
                if index > 0 {
                    Rectangle()
                        .fill(LumaTheme.outlineVariant)
                        .frame(height: 1)
                }
                NavigationLink(value: product.id) {
                    ProductRow(
                        summary: product,
                        alternativeUnitSummary: catalog.alternativeUnitSummaries[product.id]
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("product-row-\(product.name)")
            }
        }
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
        .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if catalog.isLoading {
                ProgressView("Memuat produk…")
                    .tint(LumaTheme.primary)
                    .padding(.vertical, 12)
            } else if let errorMessage = catalog.errorMessage {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(LumaTheme.warning)
                    .accessibilityHidden(true)

                Text("Produk gagal dimuat")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .multilineTextAlignment(.center)

                Text(errorMessage)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)

                Button("Coba lagi") {
                    Task { await catalog.refresh() }
                }
                .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
                .padding(.top, 4)
            } else {
                Image(systemName: emptyIconName)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(emptyIconColor)
                    .frame(width: 48, height: 48)
                    .background(emptyIconBg, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                    .accessibilityHidden(true)

                Text(emptyTitle)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .multilineTextAlignment(.center)

                Text(emptyMessage)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)

                if !catalog.isSearching && catalog.filter == .active {
                    Button {
                        searchFocused = false
                        scanPrefill = nil
                        showCreate = true
                    } label: {
                        Label("Tambah produk", systemImage: "plus")
                    }
                    .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
                    .accessibilityIdentifier("products-add-empty")
                    .padding(.top, 4)
                }
            }
        }
        .padding(LumaTheme.gutterLG)
        .frame(maxWidth: .infinity)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
    }

    private var emptyIconName: String {
        if catalog.isSearching { return "magnifyingglass" }
        switch catalog.filter {
        case .active: return "shippingbox"
        case .negativeStock: return "checkmark.circle.fill"
        case .archived: return "archivebox"
        }
    }

    private var emptyIconColor: Color {
        if catalog.isSearching { return LumaTheme.primary }
        switch catalog.filter {
        case .active: return LumaTheme.primary
        case .negativeStock: return LumaTheme.success
        case .archived: return LumaTheme.onSurfaceVariant
        }
    }

    private var emptyIconBg: Color {
        if catalog.isSearching { return LumaTheme.background }
        switch catalog.filter {
        case .active: return LumaTheme.background
        case .negativeStock: return LumaTheme.successContainer
        case .archived: return LumaTheme.surfaceVariant
        }
    }

    private var emptyTitle: String {
        if catalog.isSearching {
            return "Produk tidak ditemukan"
        }
        switch catalog.filter {
        case .active: return "Belum ada produk"
        case .negativeStock: return "Tidak ada stok minus"
        case .archived: return "Belum ada produk diarsipkan"
        }
    }

    private var emptyMessage: String {
        if catalog.isSearching {
            return "Coba kata kunci lain, atau periksa ejaan nama dan barcode."
        }
        switch catalog.filter {
        case .active:
            return "Tambahkan produk pertama supaya bisa langsung dijual."
        case .negativeStock:
            return "Semua produk aktif punya saldo nol atau lebih."
        case .archived:
            return "Produk yang diarsipkan muncul di sini dan bisa dipulihkan."
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 12) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onWarningContainer)
            Spacer(minLength: 0)
            Button("Coba lagi") {
                Task { await catalog.refresh() }
            }
            .font(LumaTheme.labelMD)
            .foregroundStyle(LumaTheme.primary)
            .frame(minHeight: LumaTheme.minimumHitTarget)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glacierCard(
            background: LumaTheme.warningContainer,
            borderColor: LumaTheme.warning.opacity(0.2),
            radius: LumaTheme.radiusLG
        )
    }
}

/// One D06 row: leading contextual badge, name + stock/unit subtitle, right-aligned price + chevron.
private struct ProductRow: View {
    let summary: ProductSummary
    let alternativeUnitSummary: String?

    private var isNegativeActive: Bool {
        summary.isActive && summary.balance.isNegative
    }

    private var iconBg: Color {
        if !summary.isActive { return LumaTheme.surfaceVariant }
        return isNegativeActive ? LumaTheme.warningContainer : LumaTheme.background
    }

    private var iconFg: Color {
        if !summary.isActive { return LumaTheme.onSurfaceVariant }
        return isNegativeActive ? LumaTheme.warning : LumaTheme.primary
    }

    private var subtitleText: String {
        let stockText = ProductFormat.stock(summary.balance, unit: summary.baseUnitLabel)
        if !summary.isActive {
            return "Diarsipkan · \(stockText)"
        }
        if let alternativeUnitSummary, !alternativeUnitSummary.isEmpty {
            return "\(stockText) · \(alternativeUnitSummary)"
        }
        return stockText
    }

    private var usesEggOutlineGlyph: Bool {
        summary.name.localizedCaseInsensitiveContains("telur")
    }

    @ViewBuilder
    private var categoryGlyph: some View {
        if usesEggOutlineGlyph {
            LumaEggOutlineGlyph()
                .fill(iconFg, style: FillStyle(eoFill: true))
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: ProductFormat.symbolName(forProductNamed: summary.name, unit: summary.baseUnitLabel))
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(iconFg)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            categoryGlyph
                .frame(width: 40, height: 40)
                .background(iconBg, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.name)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(summary.isActive ? LumaTheme.navyInk : LumaTheme.onSurfaceVariant)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if isNegativeActive {
                    Text("Stok \(ProductFormat.stock(summary.balance, unit: summary.baseUnitLabel))")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onWarningContainer)
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(LumaTheme.warningContainer, in: Capsule())
                        .accessibilityIdentifier("product-stock-negative")
                } else {
                    Text(subtitleText)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Text(MoneyDisplay.rupiah(summary.sellingPrice))
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(summary.isActive ? LumaTheme.navyInk : LumaTheme.onSurfaceVariant)
                    .monospacedDigit()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 68)
        .contentShape(Rectangle())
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
        if let alternativeUnitSummary, !alternativeUnitSummary.isEmpty {
            parts.append(alternativeUnitSummary)
        }
        if !summary.isActive {
            parts.append("diarsipkan")
        }
        if summary.balance.isNegative {
            parts.append("stok minus")
        }
        return parts.joined(separator: ", ")
    }
}
