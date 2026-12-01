import SwiftUI
import LumaStore

/// D14 Keranjang: search, add, edit quantity, remove, subtotal, total and the
/// disabled-when-empty Lanjut bayar action.
struct CartView: View {
    @ObservedObject var model: CartModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore
    @Environment(\.dismiss) private var dismiss

    @State private var showClearConfirm = false
    @State private var showPayment = false
    @State private var showScan = false
    @State private var showCreateProduct = false
    /// Barcode scanned for a product that does not exist yet.
    @State private var pendingBarcode: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let errorMessage = model.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.amber)
                    }

                    scanRow

                    if model.needsCartReload {
                        reloadBanner
                    }

                    if model.isQuerying {
                        searchSection
                    }

                    lineSection
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Keranjang")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $model.searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Cari nama atau kode"
            )
            .safeAreaInset(edge: .bottom, spacing: 0) { totalBar }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("Kosongkan keranjang", systemImage: "trash")
                    }
                    .disabled(model.isEmpty || model.isBusy)
                }
            }
        }
        .task { await model.load() }
        .task(id: model.searchText) {
            if model.isQuerying {
                try? await Task.sleep(for: .milliseconds(200))
            }
            await model.search()
        }
        .confirmationDialog(
            "Kosongkan keranjang?",
            isPresented: $showClearConfirm,
            titleVisibility: .visible
        ) {
            Button("Kosongkan", role: .destructive) {
                Task { await model.clear() }
            }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Semua baris dihapus dari keranjang. Tindakan ini tidak bisa dibatalkan.")
        }
        .sheet(isPresented: $showPayment) {
            PaymentView(cart: model)
        }
        .sheet(isPresented: $showScan, onDismiss: openPendingProductForm) {
            ScanView(
                store: scanner,
                mode: .sale,
                cart: model,
                onAddProduct: { code in
                    pendingBarcode = code
                    showScan = false
                },
                onOpenProduct: { _ in },
                onCaptured: { _ in }
            )
        }
        .sheet(isPresented: $showCreateProduct) {
            ProductFormView(
                catalog: catalog,
                product: nil,
                scanner: scanner,
                prefillBarcode: pendingBarcode
            ) { _ in
                pendingBarcode = nil
                Task { await model.load() }
            }
        }
    }

    /// D12 entry from the selling screen.
    private var scanRow: some View {
        Button {
            showScan = true
        } label: {
            Label("Scan barcode", systemImage: "barcode.viewfinder")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
        }
        .buttonStyle(.bordered)
        .tint(LumaTheme.forest)
        .accessibilityHint("Kamera menambah satu unit ke keranjang")
    }

    /// The sale was saved but the follow-up cart read failed; one tap re-reads
    /// it. The lines are already dropped locally.
    private var reloadBanner: some View {
        Button {
            Task { await model.load() }
        } label: {
            Label("Penjualan sudah tersimpan. Ketuk untuk memuat ulang keranjang.", systemImage: "arrow.clockwise")
                .font(LumaTheme.helper)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .tint(LumaTheme.amber)
    }

    private func openPendingProductForm() {
        guard pendingBarcode != nil else { return }
        showCreateProduct = true
    }

    // MARK: - Search

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hasil pencarian")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))

            if model.isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            } else if model.results.isEmpty {
                Text("Tidak ada produk aktif yang cocok dengan \"\(model.searchText)\".")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            } else {
                VStack(spacing: 0) {
                    ForEach(model.results) { product in
                        SearchResultRow(product: product, isBusy: model.isBusy) {
                            Task { await model.add(product) }
                        }
                        if product.id != model.results.last?.id {
                            Divider()
                        }
                    }
                }
                .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                        .stroke(LumaTheme.ink.opacity(0.1))
                )
            }
        }
    }

    // MARK: - Lines

    private var lineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.isEmpty {
                Text("Isi keranjang")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
            }

            if model.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "cart")
                        .font(.largeTitle)
                        .foregroundStyle(LumaTheme.forest.opacity(0.6))
                    Text("Keranjang masih kosong")
                        .font(LumaTheme.sectionTitle)
                        .foregroundStyle(LumaTheme.ink)
                    Text("Cari produk lewat nama atau barcode di kolom pencarian untuk mulai.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.lines) { line in
                        CartLineRow(line: line, model: model)
                        if line.id != model.lines.last?.id {
                            Divider()
                        }
                    }
                }
                .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                        .stroke(LumaTheme.ink.opacity(0.1))
                )
            }
        }
    }

    // MARK: - Total bar

    private var totalBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Subtotal")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                Spacer()
                Text(MoneyDisplay.rupiah(model.subtotal))
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink)
            }

            HStack(alignment: .firstTextBaseline) {
                Text("Total")
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                Spacer()
                Text(MoneyDisplay.rupiah(model.total))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
            }

            Button {
                showPayment = true
            } label: {
                Text("Lanjut bayar")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
            .disabled(model.isEmpty || model.isBusy || model.isCheckingOut)
        }
        .padding(16)
        .background(.ultraThinMaterial)
    }
}

/// One search hit with its live price and balance.
private struct SearchResultRow: View {
    let product: ProductSummary
    let isBusy: Bool
    let onAdd: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(product.name)
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                Text("\(MoneyDisplay.rupiah(product.sellingPrice)) per \(product.baseUnitLabel)")
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
                Text(ProductFormat.stock(product.balance, unit: product.baseUnitLabel))
                    .font(.caption)
                    .foregroundStyle(
                        product.balance.isNegative ? LumaTheme.amber : LumaTheme.ink.opacity(0.6)
                    )
            }

            Spacer(minLength: 8)

            Button(action: onAdd) {
                Label("Tambah", systemImage: "plus")
                    .font(LumaTheme.helper)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .disabled(isBusy)
        }
        .padding(12)
    }
}

/// One cart line with a quantity field, step buttons and the row total.
private struct CartLineRow: View {
    let line: CartLine
    @ObservedObject var model: CartModel

    @State private var text: String
    @State private var rowError: String?
    @FocusState private var isEditingQuantity: Bool

    init(line: CartLine, model: CartModel) {
        self.line = line
        self.model = model
        _text = State(initialValue: line.quantity.displayText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.productName)
                        .font(LumaTheme.body.weight(.semibold))
                        .foregroundStyle(LumaTheme.ink)
                    Text("\(MoneyDisplay.rupiah(line.unitPrice)) per \(line.unitLabel)")
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    if line.isProductArchived {
                        Text("Produk diarsipkan")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LumaTheme.amber)
                    }
                    if line.balance.isNegative {
                        Text("Stok tercatat kurang. Penjualan tetap bisa dilanjutkan.")
                            .font(.caption)
                            .foregroundStyle(LumaTheme.amber)
                    }
                }

                Spacer(minLength: 8)

                Text(MoneyDisplay.rupiah(line.lineGross))
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
            }

            HStack(spacing: 8) {
                Button {
                    commitStep(-1)
                } label: {
                    Image(systemName: "minus")
                        .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .disabled(line.quantity <= line.increment || model.isBusy)
                .accessibilityLabel("Kurangi jumlah")

                TextField("Jumlah", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .frame(minWidth: 64, minHeight: LumaTheme.minimumHitTarget)
                    .focused($isEditingQuantity)
                    .onSubmit { commitTyped() }
                    .accessibilityLabel("Jumlah \(line.productName)")

                Button {
                    commitStep(1)
                } label: {
                    Image(systemName: "plus")
                        .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .disabled(model.isBusy)
                .accessibilityLabel("Tambah jumlah")

                Text(line.unitLabel)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))

                Spacer(minLength: 8)

                Button(role: .destructive) {
                    Task { await model.remove(line) }
                } label: {
                    Image(systemName: "trash")
                        .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderless)
                .disabled(model.isBusy)
                .accessibilityLabel("Hapus \(line.productName)")
            }

            if let rowError {
                Text(rowError)
                    .font(.caption)
                    .foregroundStyle(LumaTheme.amber)
            }
        }
        .padding(12)
        .onChange(of: line.quantity) { _, newValue in
            text = newValue.displayText
        }
        .onChange(of: isEditingQuantity) { _, editing in
            if !editing {
                commitTyped()
            }
        }
    }

    private func commitStep(_ direction: Int) {
        Task {
            if let message = await model.step(line, by: direction) {
                rowError = message
            } else {
                rowError = nil
            }
        }
    }

    private func commitTyped() {
        let quantity: Quantity
        do {
            quantity = try Quantity.parse(text)
        } catch {
            rowError = StoreErrorMessage.text(
                for: error,
                fallback: "Jumlah tidak valid."
            )
            return
        }
        guard quantity.thousandths != line.quantity.thousandths else {
            rowError = nil
            return
        }
        Task {
            if let message = await model.setQuantity(
                lineID: line.id,
                thousandths: quantity.thousandths
            ) {
                rowError = message
                text = line.quantity.displayText
            } else {
                rowError = nil
            }
        }
    }
}
