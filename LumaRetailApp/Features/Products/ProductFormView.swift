import SwiftUI
import LumaStore

/// D07 Tambah/Edit produk.
///
/// The main fields stay short: name, selling price, base unit, barcode.
/// "Detail lainnya" opens the optional fields. Validation runs before the write
/// and the sheet stays open on failure so saving can be retried.
struct ProductFormView: View {
    @ObservedObject var catalog: ProductCatalogModel
    /// `nil` creates a product; a value edits that product.
    let product: Product?
    let scanner: any BarcodeStore
    let onSaved: (Product) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var priceText: String
    @State private var unitLabel: String
    @State private var barcode: String
    @State private var category: String
    @State private var incrementText: String
    @State private var openingText: String
    @State private var openingCostText: String
    @State private var lastCostText: String

    @State private var showDetails = false
    @State private var showScan = false
    @State private var showUnitForm = false
    @State private var units: [ProductUnit] = []
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var didSave = false
    @State private var showDiscardConfirm = false

    init(
        catalog: ProductCatalogModel,
        product: Product?,
        scanner: any BarcodeStore,
        prefillBarcode: String? = nil,
        onSaved: @escaping (Product) -> Void
    ) {
        self.catalog = catalog
        self.product = product
        self.scanner = scanner
        self.onSaved = onSaved

        _name = State(initialValue: product?.name ?? "")
        _priceText = State(initialValue: ProductFormat.rupiahFieldText(product?.sellingPrice))
        _unitLabel = State(initialValue: product?.baseUnitLabel ?? "pcs")
        _barcode = State(initialValue: product?.barcode ?? prefillBarcode ?? "")
        _category = State(initialValue: product?.category ?? "")
        _incrementText = State(
            initialValue: product.map { $0.baseIncrement.displayText } ?? "1"
        )
        _openingText = State(initialValue: "")
        _openingCostText = State(initialValue: "")
        _lastCostText = State(
            initialValue: product?.lastCost.map { MoneyDisplay.grouped(Int($0.rupiah)) } ?? ""
        )
        _showDetails = State(initialValue: false)
    }

    private var isEditing: Bool { product != nil }

    /// The base unit is fixed once stock history exists (UI brief D08).
    private var locksBaseUnit: Bool {
        product?.hasMovements == true
    }

    /// The last cost of a product fed by goods receipts comes from the stock
    /// movement, not from the owner's free text: editing it here would desync
    /// D07 from the history and from the next costless receipt (LR-3.3 audit).
    /// A cost entered by hand or as opening stock stays editable.
    private var locksLastCost: Bool {
        product?.costSource == .receipt
    }

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.amber)
                    }
                }

                Section {
                    labeledField(
                        "Nama produk",
                        helper: "Wajib. Muncul di daftar produk dan struk."
                    ) {
                        TextField("Contoh: Kopi Bubuk", text: $name)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.next)
                            .accessibilityIdentifier("product-form-name")
                    }

                    labeledField(
                        "Harga jual (Rp)",
                        helper: "Rupiah bulat, tanpa desimal."
                    ) {
                        TextField("Contoh: 25000", text: $priceText)
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("product-form-price")
                    }

                    labeledField(
                        "Satuan dasar",
                        helper: locksBaseUnit
                            ? "Tidak bisa diubah karena produk sudah punya riwayat stok."
                            : "Satuan terkecil yang dijual, misalnya pcs atau kg."
                    ) {
                        TextField("Contoh: pcs", text: $unitLabel)
                            .textInputAutocapitalization(.never)
                            .disabled(locksBaseUnit)
                    }

                    labeledField(
                        "Barcode",
                        helper: "Opsional. Angka nol di depan tetap disimpan."
                    ) {
                        HStack(spacing: 8) {
                            TextField("Kosongkan bila tidak ada", text: $barcode)
                                .keyboardType(.asciiCapable)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()

                            Button {
                                showScan = true
                            } label: {
                                Label("Scan", systemImage: "barcode.viewfinder")
                                    .labelStyle(.iconOnly)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.bordered)
                            .tint(LumaTheme.forest)
                            .accessibilityLabel("Scan barcode")
                        }
                    }
                } header: {
                    Text("Wajib")
                }

                Section {
                    DisclosureGroup(isExpanded: $showDetails) {
                        labeledField("Kategori", helper: "Opsional.") {
                            TextField("Contoh: Minuman", text: $category)
                                .textInputAutocapitalization(.words)
                        }

                        labeledField(
                            "Kelipatan jual",
                            helper: locksBaseUnit
                                ? "Tidak bisa diubah karena produk sudah punya riwayat stok."
                                : "Langkah terkecil saat menjual, dalam satuan dasar."
                        ) {
                            TextField("Contoh: 1", text: $incrementText)
                                .keyboardType(.decimalPad)
                                .disabled(locksBaseUnit)
                        }

                        if isEditing {
                            labeledField(
                                "Biaya terakhir per \(unitLabel.isEmpty ? "satuan" : unitLabel)",
                                helper: locksLastCost
                                    ? "Mengikuti penerimaan stok terakhir. Untuk mengubahnya, catat penerimaan baru."
                                    : "Opsional. Kosongkan bila belum diketahui."
                            ) {
                                TextField("Belum dicatat", text: $lastCostText)
                                    .keyboardType(.numberPad)
                                    .disabled(locksLastCost)
                            }
                        } else {
                            labeledField(
                                "Saldo awal",
                                helper: "Opsional. Dicatat sebagai pergerakan Saldo awal."
                            ) {
                                TextField("Contoh: 12", text: $openingText)
                                    .keyboardType(.decimalPad)
                            }

                            labeledField(
                                "Biaya awal per satuan",
                                helper: "Opsional. Isi setelah saldo awal diisi."
                            ) {
                                TextField("Contoh: 18000", text: $openingCostText)
                                    .keyboardType(.numberPad)
                            }
                        }

                        if isEditing {
                            alternativeUnitsRows
                        }
                    } label: {
                        Text("Detail lainnya")
                            .font(LumaTheme.body.weight(.semibold))
                            .foregroundStyle(LumaTheme.forest)
                    }
                } footer: {
                    if let source = product?.costSource, isEditing {
                        Text("Sumber biaya terakhir: \(source.displayName).")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle(isEditing ? "Edit produk" : "Tambah produk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        if isDirty, !didSave {
                            showDiscardConfirm = true
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Simpan") { save() }
                            .accessibilityIdentifier("product-form-save")
                    }
                }
            }
            .interactiveDismissDisabled(isDirty && !didSave)
            .alert("Buang perubahan?", isPresented: $showDiscardConfirm) {
                Button("Buang", role: .destructive) { dismiss() }
                Button("Lanjut mengisi", role: .cancel) {}
            } message: {
                Text("Isian yang belum disimpan akan hilang.")
            }
            .sheet(isPresented: $showScan) {
                ScanView(
                    store: scanner,
                    mode: .capture,
                    onAddProduct: { _ in },
                    onOpenProduct: { _ in },
                    onCaptured: { code in barcode = code }
                )
            }
            .sheet(isPresented: $showUnitForm) {
                if let product {
                    UnitFormView(catalog: catalog, product: product, unit: nil) { _ in
                        Task { await loadUnits() }
                    }
                }
            }
            .task { await loadUnits() }
        }
    }

    /// D07: the alternative units of an existing product live inside
    /// "Detail lainnya" (Design Brief D07), added through the same D09 sheet
    /// D08 uses and shown with the `1 dus = 40 bungkus` preview.
    @ViewBuilder
    private var alternativeUnitsRows: some View {
        Text("Satuan lain")
            .font(LumaTheme.helper)
            .foregroundStyle(LumaTheme.ink.opacity(0.7))

        if units.isEmpty {
            Text("Belum ada satuan lain. Produk dijual dalam \(unitLabel.isEmpty ? "satuan dasar" : unitLabel).")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
        } else {
            ForEach(units) { unit in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(unit.label)
                            .font(LumaTheme.body)
                            .foregroundStyle(LumaTheme.ink)
                        if let equivalence = unit.equivalenceText(baseUnitLabel: unitLabel) {
                            Text(equivalence)
                                .font(.caption)
                                .foregroundStyle(LumaTheme.ink.opacity(0.6))
                        }
                    }
                    Spacer(minLength: 8)
                    Text(unit.sellingPrice.map(MoneyDisplay.rupiah) ?? "Tidak dijual")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
            }
        }

        Button {
            showUnitForm = true
        } label: {
            Label("Tambah satuan", systemImage: "plus")
        }
        .disabled(product?.isActive != true)

        Text("Satuan lain dijual dalam jumlah bulat, misalnya 1 dus = 40 bungkus. Satuan dasar tetap dipakai untuk stok.")
            .font(.caption)
            .foregroundStyle(LumaTheme.ink.opacity(0.55))
    }

    private func loadUnits() async {
        guard let product else {
            units = []
            return
        }
        units = (try? await catalog.units(productID: product.id)) ?? []
    }

    // MARK: - Field helper

    private func labeledField<Field: View>(
        _ title: String,
        helper: String,
        @ViewBuilder field: () -> Field
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
            field()
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink)
            Text(helper)
                .font(.caption)
                .foregroundStyle(LumaTheme.ink.opacity(0.55))
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    // MARK: - Save

    private var snapshot: Snapshot {
        Snapshot(
            name: name,
            priceText: priceText,
            unitLabel: unitLabel,
            barcode: barcode,
            category: category,
            incrementText: incrementText,
            openingText: openingText,
            openingCostText: openingCostText,
            lastCostText: lastCostText
        )
    }

    private var isDirty: Bool {
        snapshot != initialSnapshot
    }

    private var initialSnapshot: Snapshot {
        Snapshot(
            name: product?.name ?? "",
            priceText: ProductFormat.rupiahFieldText(product?.sellingPrice),
            unitLabel: product?.baseUnitLabel ?? "pcs",
            barcode: product?.barcode ?? "",
            category: product?.category ?? "",
            incrementText: product.map { $0.baseIncrement.displayText } ?? "1",
            openingText: "",
            openingCostText: "",
            lastCostText: product?.lastCost.map { MoneyDisplay.grouped(Int($0.rupiah)) } ?? ""
        )
    }

    private func save() {
        guard !isSaving else { return }
        errorMessage = nil

        let draft: ProductDraft
        do {
            draft = try makeDraft()
        } catch {
            errorMessage = StoreErrorMessage.text(for: error, fallback: "Periksa isian produk.")
            return
        }

        isSaving = true
        Task {
            do {
                let saved: Product
                if isEditing {
                    saved = try await catalog.update(draft)
                } else {
                    saved = try await catalog.create(draft)
                }
                didSave = true
                onSaved(saved)
                dismiss()
            } catch {
                errorMessage = StoreErrorMessage.text(
                    for: error,
                    fallback: "Produk gagal disimpan. Coba lagi."
                )
                showDetails = true
            }
            isSaving = false
        }
    }

    private func makeDraft() throws -> ProductDraft {
        // Validate through the store's own rules so the message matches the
        // constraint the write would hit.
        let normalizedName = try ProductValidator.normalizedName(name)
        let normalizedUnit = try ProductValidator.normalizedUnitLabel(unitLabel)
        let normalizedCategory = try ProductValidator.normalizedCategory(category)
        let normalizedBarcode = try ProductValidator.normalizedBarcode(barcode)
        let price = try ProductValidator.validatedPrice(try ProductFormat.parseRupiah(priceText))
        let increment = try ProductValidator.validatedIncrement(
            incrementText.trimmingCharacters(in: .whitespaces).isEmpty
                ? .one
                : try Quantity.parse(incrementText)
        )

        var openingQuantity: Quantity?
        var openingCost: Int64?
        if !isEditing {
            openingQuantity = try ProductFormat.parseOptionalQuantity(openingText)
            openingCost = try ProductFormat.parseOptionalRupiah(openingCostText)
            _ = try ProductValidator.validatedOpening(quantity: openingQuantity, cost: openingCost)
        }

        let lastCost: Int64? = isEditing
            ? try ProductFormat.parseOptionalRupiah(lastCostText)
            : nil

        return ProductDraft(
            id: product?.id,
            name: normalizedName,
            category: normalizedCategory,
            baseUnitLabel: normalizedUnit,
            baseIncrement: increment,
            sellingPriceRupiah: price.rupiah,
            barcode: normalizedBarcode,
            openingQuantity: openingQuantity,
            openingCostRupiah: openingCost,
            lastCostRupiah: lastCost,
            costSource: lastCost == nil ? nil : (product?.costSource ?? .manual)
        )
    }

    private struct Snapshot: Equatable {
        var name: String
        var priceText: String
        var unitLabel: String
        var barcode: String
        var category: String
        var incrementText: String
        var openingText: String
        var openingCostText: String
        var lastCostText: String
    }
}
