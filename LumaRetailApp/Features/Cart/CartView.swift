import SwiftUI
import LumaDomain
import LumaStore

/// D14 Keranjang: search, add, edit quantity, remove, the D15 discount sheet,
/// subtotal, discount and PPN rows, the final total and the disabled-when-empty
/// Lanjut bayar action.
struct CartView: View {
    @ObservedObject var model: CartModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore
    @Environment(\.dismiss) private var dismiss

    @State private var showClearConfirm = false
    @State private var showPayment = false
    @State private var showScan = false
    @State private var showCreateProduct = false
    @State private var showDiscount = false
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

                    // LR-3.1 QA S1: a nominal discount that no longer fits is
                    // dropped, and the owner is told once. The next cart change
                    // or the Tutup button clears it; it never rides on
                    // `errorMessage`, which every change resets.
                    if let discountNotice = model.discountNotice {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Label(discountNotice, systemImage: "info.circle")
                                .font(LumaTheme.helper)
                                .foregroundStyle(LumaTheme.amber)
                            Spacer(minLength: 8)
                            Button("Tutup") {
                                model.dismissDiscountNotice()
                            }
                            .font(LumaTheme.helper)
                            .tint(LumaTheme.forest)
                            .accessibilityIdentifier("cart-discount-notice-dismiss")
                        }
                        .accessibilityIdentifier("cart-discount-notice")
                    }

                    scanRow

                    if model.needsCartReload {
                        reloadBanner
                    }

                    if model.isReviewPending {
                        reviewBanner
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
                        .accessibilityIdentifier("cart-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showDiscount = true
                    } label: {
                        Label("Diskon", systemImage: "tag")
                    }
                    .disabled(model.isEmpty || model.isBusy || model.isReviewPending)
                    .accessibilityIdentifier("cart-discount-open")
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
        .task {
            await model.load()
            #if DEBUG
            // CI screenshot route (LR-3.2 Bagian D): open the D15 sheet once
            // the cart is readable, so the capture shows a filled sheet
            // instead of an empty one. Debug only: a release build has no
            // such branch and D15 still needs the Diskon tap.
            if ScreenshotScreen.requested() == .d15 {
                showDiscount = true
            }
            #endif
        }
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
        .sheet(isPresented: $showDiscount) {
            DiscountSheetView(model: DiscountSheetModel(cart: model))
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
                onCaptured: { _ in },
                onOpenCart: { showScan = false }
            )
        }
        // Batal and Buang close D07 without onSaved, so the scanned code is
        // cleared here or it reopens the form on the next scan.
        .sheet(isPresented: $showCreateProduct, onDismiss: { pendingBarcode = nil }) {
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

    /// A price or the PPN setting changed while this cart was open. The totals
    /// on screen are the ones the cashier already saw; one tap recalculates.
    private var reviewBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                model.review.message ?? "Harga atau setelan PPN berubah.",
                systemImage: "exclamationmark.triangle"
            )
            .font(LumaTheme.helper)
            .foregroundStyle(LumaTheme.ink)

            Button {
                Task { await model.confirmPricing() }
            } label: {
                Text("Konfirmasi total baru")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.amber)
            .disabled(model.isBusy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(LumaTheme.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.amber.opacity(0.35))
        )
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

            discountRow

            if model.isTaxed {
                HStack {
                    Text("PPN (\(PercentText.text(basisPoints: model.taxRateBasisPoints))%)")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    Spacer()
                    Text(MoneyDisplay.rupiah(model.taxAmount))
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink)
                }
                .accessibilityIdentifier("cart-tax")
            }

            HStack(alignment: .firstTextBaseline) {
                Text("Total")
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                Spacer()
                Text(MoneyDisplay.rupiah(model.total))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                    .accessibilityIdentifier("cart-total")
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
            .accessibilityIdentifier("cart-pay")
            // The button locks the total on screen: an unconfirmed repricing or
            // a running write must never open payment on a stale amount.
            .disabled(isPaymentBlocked)
        }
        .padding(16)
        .background(.ultraThinMaterial)
    }

    private var isPaymentBlocked: Bool {
        model.isEmpty || model.isBusy || model.isCheckingOut || model.isReviewPending
    }

    /// The discount row exists only while a discount stands, exactly like the
    /// PPN row. The toolbar `Diskon` item is the entry point, and tapping the
    /// row reopens D15 to change or clear it.
    @ViewBuilder
    private var discountRow: some View {
        if model.discount != .none {
            Button {
                showDiscount = true
            } label: {
                HStack {
                    Text(discountLabel)
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    Spacer()
                    Text(MoneyDisplay.rupiah(Money(rupiah: -model.discountAmount.rupiah)))
                        .font(LumaTheme.helper.monospacedDigit())
                        .foregroundStyle(LumaTheme.ink)
                }
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy || model.isReviewPending)
            .accessibilityIdentifier("cart-discount")
        }
    }

    private var discountLabel: String {
        switch model.discount {
        case .none:
            return ""
        case .amount:
            return "Nominal"
        case .percent(let basisPoints):
            return "Diskon \(PercentText.text(basisPoints: basisPoints))%"
        }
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
            .accessibilityIdentifier("cart-add-\(product.name)")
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
                    // The warning compares base quantities, so `1 dus` is
                    // checked against the balance in bungkus.
                    if line.balance.isNegative
                        || line.baseQuantity.thousandths > line.balance.thousandths {
                        Text("Stok tercatat kurang dari jumlah di keranjang. Penjualan tetap bisa dilanjutkan.")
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

                unitPicker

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

    /// D14: a picker only on rows where the product has more than one sellable
    /// unit. The stepper, the price and the row total follow the chosen unit.
    @ViewBuilder
    private var unitPicker: some View {
        if line.availableUnits.count > 1 {
            Menu {
                ForEach(line.availableUnits) { unit in
                    Button {
                        commitUnit(unit)
                    } label: {
                        if unit.id == line.productUnitID {
                            Label(unit.label, systemImage: "checkmark")
                        } else {
                            Text(unit.label)
                        }
                    }
                }
            } label: {
                Label(line.unitLabel, systemImage: "chevron.up.chevron.down")
                    .font(LumaTheme.helper)
                    .labelStyle(.titleAndIcon)
            }
            .disabled(model.isBusy)
            .accessibilityLabel("Satuan \(line.productName)")
        } else {
            Text(line.unitLabel)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
        }
    }

    private func commitUnit(_ unit: ProductUnit) {
        Task {
            if let message = await model.setUnit(line, unitID: unit.id) {
                rowError = message
            } else {
                rowError = nil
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
