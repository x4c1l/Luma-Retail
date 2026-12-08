import SwiftUI
import LumaDomain
import LumaStore

/// D14 Keranjang: search, add, edit quantity, remove, the D15 discount sheet,
/// subtotal, discount and PPN rows, the final total and the disabled-when-empty
/// Lanjut bayar action.
///
/// Visual contract: `d14_keranjang` (Glacier Blue). The cart is one ice-blue
/// canvas with white cards: item cards, a subtotal/discount card, and a sticky
/// `Total tagihan` dock with the primary `Lanjut bayar` pill. The dock is
/// absent while the cart is empty, so an empty cart cannot reach payment.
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
                            .tint(LumaTheme.primary)
                            .accessibilityIdentifier("cart-discount-notice-dismiss")
                        }
                        .padding(12)
                        .glacierCard(
                            background: LumaTheme.warningContainer,
                            borderColor: LumaTheme.warning.opacity(0.35)
                        )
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

                    if !model.isEmpty {
                        summaryCard
                    }
                }
                .padding(16)
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .navigationTitle("Keranjang")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $model.searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Cari nama atau kode"
            )
            // The dock exists only while the cart is filled, so an empty cart
            // has no `Lanjut bayar` action at all (D14: kosong tidak bisa bayar).
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !model.isEmpty {
                    totalBar
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Label("Tutup keranjang", systemImage: "chevron.left")
                    }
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
                .font(LumaTheme.labelLG)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
        }
        .buttonStyle(.bordered)
        .tint(LumaTheme.primary)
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
                    .font(LumaTheme.labelLG)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle(
                backgroundColor: LumaTheme.warning,
                minHeight: LumaTheme.minimumHitTarget
            ))
            .disabled(model.isBusy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glacierCard(
            background: LumaTheme.warningContainer,
            borderColor: LumaTheme.warning.opacity(0.35)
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
                .foregroundStyle(LumaTheme.onSurfaceVariant)

            if model.isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            } else if model.results.isEmpty {
                Text("Tidak ada produk aktif yang cocok dengan \"\(model.searchText)\".")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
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
                .glacierCard()
            }
        }
    }

    // MARK: - Lines

    private var lineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.isEmpty {
                Text("Isi keranjang")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }

            if model.isEmpty {
                emptyState
            } else {
                VStack(spacing: 0) {
                    ForEach(model.lines) { line in
                        CartLineRow(line: line, model: model)
                        if line.id != model.lines.last?.id {
                            Divider()
                        }
                    }
                }
                .glacierCard()
            }
        }
    }

    /// Stitch `d14_keranjang` empty state: the rounded cart glyph, the empty
    /// title and one line of guidance. The search field above (`.searchable`)
    /// and the Scan button are the two ways in; there is no catalog detour
    /// from inside the cart sheet.
    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "cart")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(LumaTheme.primary)
                .frame(width: 64, height: 64)
                .background(
                    LumaTheme.primaryContainer,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG)
                )
            Text("Keranjang masih kosong")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.ink)
            Text("Ketik nama atau kode barang di kolom pencarian, atau pindai barcode untuk mulai.")
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - Summary & total

    /// Stitch `d14_keranjang` summary card: subtotal, PPN only while active,
    /// and the discount row. The row doubles as the D15 entry point: it reads
    /// `Tambah diskon` when nothing stands, and the discount kind when one
    /// does, so the cashier can change or clear it from the same place.
    private var summaryCard: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Subtotal (\(model.lines.count) item)")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                Spacer()
                Text(MoneyDisplay.rupiah(model.subtotal))
                    .font(LumaTheme.bodyMD.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
            }

            if model.isTaxed {
                HStack {
                    Text("PPN (\(PercentText.text(basisPoints: model.taxRateBasisPoints))%)")
                        .font(LumaTheme.bodyMD)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                    Spacer()
                    Text(MoneyDisplay.rupiah(model.taxAmount))
                        .font(LumaTheme.bodyMD.monospacedDigit())
                        .foregroundStyle(LumaTheme.ink)
                }
                .accessibilityIdentifier("cart-tax")
            }

            discountRow
        }
        .padding(16)
        .glacierCard()
    }

    /// The discount row exists always on a filled cart, exactly like the PPN
    /// row exists only while PPN stands. The toolbar `Diskon` item stays the
    /// second entry point with its own `cart-discount-open` identifier.
    private var discountRow: some View {
        Button {
            showDiscount = true
        } label: {
            HStack {
                Label(discountActionLabel, systemImage: "sell")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.primary)
                Spacer()
                Text(discountValueText)
                    .font(LumaTheme.bodyMD.monospacedDigit())
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
            .frame(minHeight: LumaTheme.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy || model.isReviewPending)
        .accessibilityIdentifier("cart-discount")
    }

    private var discountActionLabel: String {
        switch model.discount {
        case .none:
            return "Tambah diskon"
        case .amount:
            return "Nominal"
        case .percent(let basisPoints):
            return "Diskon \(PercentText.text(basisPoints: basisPoints))%"
        }
    }

    private var discountValueText: String {
        switch model.discount {
        case .none:
            return MoneyDisplay.rupiah(.zero)
        case .amount, .percent:
            return MoneyDisplay.rupiah(Money(rupiah: -model.discountAmount.rupiah))
        }
    }

    /// Stitch `d14_keranjang` sticky dock: `Total tagihan` and the primary
    /// `Lanjut bayar` pill. The total still locks while a write runs or a
    /// repricing is unconfirmed.
    private var totalBar: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Total tagihan")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                Spacer()
                Text(MoneyDisplay.rupiah(model.total))
                    .font(LumaTheme.headlineLG.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                    .accessibilityIdentifier("cart-total")
            }

            Button {
                showPayment = true
            } label: {
                Text("Lanjut bayar")
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            // The button locks the total on screen: an unconfirmed repricing or
            // a running write must never open payment on a stale amount.
            .disabled(isPaymentBlocked)
            .accessibilityIdentifier("cart-pay")
        }
        .padding(16)
        .background(LumaTheme.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
        }
    }

    private var isPaymentBlocked: Bool {
        model.isEmpty || model.isBusy || model.isCheckingOut || model.isReviewPending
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
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                Text(ProductFormat.stock(product.balance, unit: product.baseUnitLabel))
                    .font(.caption)
                    .foregroundStyle(
                        product.balance.isNegative ? LumaTheme.warning : LumaTheme.onSurfaceVariant
                    )
            }

            Spacer(minLength: 8)

            Button(action: onAdd) {
                Label("Tambah", systemImage: "plus")
                    .font(LumaTheme.labelMD)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.primary)
            .disabled(isBusy)
            .accessibilityIdentifier("cart-add-\(product.name)")
        }
        .padding(12)
    }
}

/// One cart line with a quantity field, step buttons and the row total.
///
/// Stitch `d14_keranjang` row: name and unit price on the first line with the
/// row gross at the right, a unit pill, round minus/plus steps, and a delete
/// disc. The quantity stays a text field so a typed amount works too.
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.productName)
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.ink)
                    Text("\(MoneyDisplay.rupiah(line.unitPrice)) per \(line.unitLabel)")
                        .font(LumaTheme.bodyMD)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                    if line.isProductArchived {
                        Text("Produk diarsipkan")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.warning)
                    }
                }

                Spacer(minLength: 8)

                Text(MoneyDisplay.rupiah(line.lineGross))
                    .font(LumaTheme.titleMD.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
            }

            // The warning compares base quantities, so `1 dus` is
            // checked against the balance in bungkus.
            if line.balance.isNegative
                || line.baseQuantity.thousandths > line.balance.thousandths {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(LumaTheme.warning)
                    Text(stockWarningText)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onWarningContainer)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LumaTheme.warningContainer,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM)
                )
            }

            HStack(spacing: 8) {
                unitPicker

                Spacer(minLength: 8)

                stepButton(
                    systemName: "minus",
                    tint: LumaTheme.ink,
                    fill: LumaTheme.background,
                    label: "Kurangi jumlah"
                ) {
                    commitStep(-1)
                }
                .disabled(line.quantity <= line.increment || model.isBusy)

                TextField("Jumlah", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .font(LumaTheme.titleMD.monospacedDigit())
                    .frame(minWidth: 48, minHeight: LumaTheme.minimumHitTarget)
                    .background(
                        LumaTheme.background,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM)
                    )
                    .focused($isEditingQuantity)
                    .onSubmit { commitTyped() }
                    .accessibilityLabel("Jumlah \(line.productName)")

                stepButton(
                    systemName: "plus",
                    tint: LumaTheme.onPrimary,
                    fill: LumaTheme.primary,
                    label: "Tambah jumlah"
                ) {
                    commitStep(1)
                }
                .disabled(model.isBusy)

                Button(role: .destructive) {
                    Task { await model.remove(line) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LumaTheme.onErrorContainer)
                        .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                        .background(LumaTheme.errorContainer, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy)
                .accessibilityLabel("Hapus \(line.productName)")
            }

            if let rowError {
                Text(rowError)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.warning)
            }
        }
        .padding(16)
        .onChange(of: line.quantity) { _, newValue in
            text = newValue.displayText
        }
        .onChange(of: isEditingQuantity) { _, editing in
            if !editing {
                commitTyped()
            }
        }
    }

    private var stockWarningText: String {
        if line.balance.isNegative {
            return "Stok minus (\(ProductFormat.stock(line.balance, unit: line.unitLabel))). Tetap bisa dijual."
        }
        return "Stok tercatat kurang dari jumlah di keranjang. Penjualan tetap bisa dilanjutkan."
    }

    /// D14: a picker only on rows where the product has more than one sellable
    /// unit. The stepper, the price and the row total follow the chosen unit.
    /// With a single unit the pill is static, matching the Stitch row.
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
                HStack(spacing: 4) {
                    Text(line.unitLabel)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onPrimaryContainer)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(LumaTheme.primaryContainer, in: Capsule())
            }
            .disabled(model.isBusy)
            .accessibilityLabel("Satuan \(line.productName)")
        } else {
            Text(line.unitLabel)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onPrimaryContainer)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(LumaTheme.primaryContainer, in: Capsule())
        }
    }

    private func stepButton(
        systemName: String,
        tint: Color,
        fill: Color,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                .background(fill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
