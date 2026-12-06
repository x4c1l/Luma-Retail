import SwiftUI
import LumaStore

/// D07 Tambah/Edit produk (Glacier Blue): short core fields, base unit chips,
/// optional barcode + scan, expandable "Detail lainnya" (respecting create vs
/// edit and stock/cost locks), and sticky bottom save CTA.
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
    @State private var isCustomUnit: Bool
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
    @FocusState private var focusedField: Field?

    private let initialSnapshotValues: Snapshot

    private enum Field: Hashable {
        case name
        case price
        case customUnit
        case barcode
        case opening
        case openingCost
        case lastCost
        case category
        case increment
    }

    private static let presetUnits: [(value: String, display: String)] = [
        ("bungkus", "Bungkus"),
        ("kg", "Kg"),
        ("botol", "Botol"),
        ("dus", "Dus"),
    ]

    init(
        catalog: ProductCatalogModel,
        product: Product?,
        scanner: any BarcodeStore,
        prefillBarcode: String? = nil,
        prefillName: String? = nil,
        prefillPriceText: String? = nil,
        prefillUnitLabel: String? = nil,
        onSaved: @escaping (Product) -> Void
    ) {
        self.catalog = catalog
        self.product = product
        self.scanner = scanner
        self.onSaved = onSaved

        let initialName = product?.name ?? prefillName ?? ""
        let initialPrice = product.map { ProductFormat.rupiahFieldText($0.sellingPrice) }
            ?? (prefillPriceText ?? "")
        let initialUnit = product?.baseUnitLabel ?? prefillUnitLabel ?? "bungkus"
        let matchesPreset = Self.presetUnits.contains {
            $0.value.caseInsensitiveCompare(initialUnit) == .orderedSame
        }
        let initialBarcode = product?.barcode ?? prefillBarcode ?? ""
        let initialCategory = product?.category ?? ""
        let initialIncrement = product.map { $0.baseIncrement.displayText } ?? "1"
        let initialLastCost = product?.lastCost.map { MoneyDisplay.grouped(Int($0.rupiah)) } ?? ""

        _name = State(initialValue: initialName)
        _priceText = State(initialValue: initialPrice)
        _unitLabel = State(initialValue: initialUnit)
        _isCustomUnit = State(initialValue: !matchesPreset)
        _barcode = State(initialValue: initialBarcode)
        _category = State(initialValue: initialCategory)
        _incrementText = State(initialValue: initialIncrement)
        _openingText = State(initialValue: "")
        _openingCostText = State(initialValue: "")
        _lastCostText = State(initialValue: initialLastCost)
        _showDetails = State(initialValue: false)

        self.initialSnapshotValues = Snapshot(
            name: product?.name ?? "",
            priceText: ProductFormat.rupiahFieldText(product?.sellingPrice),
            unitLabel: product?.baseUnitLabel ?? "bungkus",
            barcode: product?.barcode ?? "",
            category: initialCategory,
            incrementText: initialIncrement,
            openingText: "",
            openingCostText: "",
            lastCostText: initialLastCost
        )
    }

    private var isEditing: Bool { product != nil }

    /// The base unit is fixed once stock history exists (UI brief D08).
    private var locksBaseUnit: Bool {
        product?.hasMovements == true
    }

    /// The last cost of a product fed by goods receipts comes from the stock
    /// movement, not from the owner's free text: editing it here would desync
    /// D07 from the history and from the next costless receipt (LR-3.3 audit).
    private var locksLastCost: Bool {
        product?.costSource == .receipt
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sheetHeader

                ScrollView {
                    VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                        if let errorMessage {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(LumaTheme.warning)
                                Text(errorMessage)
                                    .font(LumaTheme.bodyMD)
                                    .foregroundStyle(LumaTheme.onWarningContainer)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glacierCard(
                                background: LumaTheme.warningContainer,
                                borderColor: LumaTheme.warning.opacity(0.25),
                                radius: LumaTheme.radiusLG
                            )
                        }

                        nameField
                        priceField
                        unitSection
                        barcodeSection
                        detailsCard
                    }
                    .padding(.horizontal, LumaTheme.gutterMD)
                    .padding(.top, 20)
                    // While a field is focused the keyboard covers the lower
                    // half; the extra bottom room keeps the last field (and
                    // its helper) scrollable above the keyboard. Unfocused
                    // layout is unchanged.
                    .padding(.bottom, focusedField == nil ? LumaTheme.gutterLG : 80)
                }
                .background(LumaTheme.background)

                if focusedField == nil {
                    stickyFooter
                }
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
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

    // MARK: - Header & Footer (`d07_tambah_edit_produk/code.html`)

    private var sheetHeader: some View {
        VStack(spacing: 10) {
            Capsule()
                .fill(LumaTheme.outline)
                .frame(width: 40, height: 4)
                .padding(.top, 10)
                .accessibilityHidden(true)

            HStack(spacing: 8) {
                Button {
                    focusedField = nil
                    if isDirty, !didSave {
                        showDiscardConfirm = true
                    } else {
                        dismiss()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(LumaTheme.navyInk)
                        .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isSaving)
                .accessibilityLabel("Tutup form produk")

                Spacer()

                Text(isEditing ? "Edit Produk" : "Tambah Produk")
                    .font(LumaTheme.headlineMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                if focusedField != nil {
                    // Keyboard dismissal lives here, not in a `.keyboard`
                    // toolbar: iOS 26 floats that toolbar over the fields.
                    GlacierKeyboardDoneButton(accessibilityIdentifier: "product-form-done") {
                        focusedField = nil
                    }
                } else {
                    Text(isEditing ? "Edit" : "Baru")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onPrimaryContainer)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(LumaTheme.primaryContainer, in: Capsule())
                }
            }
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.bottom, 10)

            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
        }
        .background(LumaTheme.surface)
    }

    private var stickyFooter: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)

            Button {
                focusedField = nil
                save()
            } label: {
                if isSaving {
                    ProgressView()
                        .tint(LumaTheme.onPrimary)
                } else {
                    Text("Simpan produk")
                }
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            .disabled(isSaving)
            .accessibilityIdentifier("product-form-save")
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 12)
            .padding(.bottom, LumaTheme.gutterMD)
        }
        .background(LumaTheme.surface)
    }

    // MARK: - Core Fields

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nama produk")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)

            TextField("Contoh: Mi Goreng", text: $name)
                .focused($focusedField, equals: .name)
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.navyInk)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .onSubmit { focusedField = .price }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .glacierCard(
                    background: LumaTheme.surface,
                    borderColor: focusedField == .name ? LumaTheme.glacierActive : LumaTheme.outline,
                    lineWidth: focusedField == .name ? 1.5 : 1,
                    radius: LumaTheme.radiusLG
                )
                .accessibilityLabel("Nama produk")
                .accessibilityIdentifier("product-form-name")
        }
    }

    private var priceField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Harga jual (Rp)")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)

            HStack(spacing: 8) {
                Text("Rp")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)

                TextField("3.500", text: $priceText)
                    .focused($focusedField, equals: .price)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .monospacedDigit()
                    .keyboardType(.numberPad)
                    .accessibilityLabel("Harga jual")
                    .accessibilityIdentifier("product-form-price")
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .glacierCard(
                background: LumaTheme.surface,
                borderColor: focusedField == .price ? LumaTheme.glacierActive : LumaTheme.outline,
                lineWidth: focusedField == .price ? 1.5 : 1,
                radius: LumaTheme.radiusLG
            )
        }
    }

    private var unitSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Satuan dasar")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)

            GlacierFlowLayout(spacing: 8) {
                ForEach(Self.presetUnits, id: \.value) { preset in
                    let selected = !isCustomUnit
                        && unitLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                            .caseInsensitiveCompare(preset.value) == .orderedSame
                    unitChip(title: preset.display, selected: selected) {
                        focusedField = nil
                        isCustomUnit = false
                        unitLabel = preset.value
                    }
                    .accessibilityIdentifier("product-form-unit-\(preset.value)")
                }

                unitChip(title: "Lainnya", selected: isCustomUnit) {
                    isCustomUnit = true
                    if Self.presetUnits.contains(where: {
                        $0.value.caseInsensitiveCompare(unitLabel) == .orderedSame
                    }) {
                        unitLabel = ""
                    }
                    focusedField = .customUnit
                }
                .accessibilityIdentifier("product-form-unit-other")
            }
            .disabled(locksBaseUnit)
            .opacity(locksBaseUnit ? 0.6 : 1)

            if isCustomUnit {
                TextField("Satuan lain, misalnya pcs atau pak", text: $unitLabel)
                    .focused($focusedField, equals: .customUnit)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .textInputAutocapitalization(.never)
                    .disabled(locksBaseUnit)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: focusedField == .customUnit ? LumaTheme.glacierActive : LumaTheme.outline,
                        lineWidth: focusedField == .customUnit ? 1.5 : 1,
                        radius: LumaTheme.radiusLG
                    )
                    .accessibilityIdentifier("product-form-unit-custom")
            }

            if locksBaseUnit {
                Text("Tidak bisa diubah karena produk sudah punya riwayat stok.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
        }
    }

    private func unitChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(LumaTheme.labelMD)
                .foregroundStyle(selected ? LumaTheme.onPrimaryContainer : LumaTheme.navyInk)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .background(
                    Capsule()
                        .fill(selected ? LumaTheme.primaryContainer : LumaTheme.surface)
                )
                .overlay(
                    Capsule()
                        .stroke(selected ? Color.clear : LumaTheme.outline, lineWidth: 1)
                )
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var barcodeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Kode barcode (opsional)")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)

            HStack(spacing: 8) {
                TextField("Kosongkan bila tidak ada", text: $barcode)
                    .focused($focusedField, equals: .barcode)
                    .font(LumaTheme.monoReceipt)
                    .foregroundStyle(LumaTheme.navyInk)
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { focusedField = nil }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: focusedField == .barcode ? LumaTheme.glacierActive : LumaTheme.outline,
                        lineWidth: focusedField == .barcode ? 1.5 : 1,
                        radius: LumaTheme.radiusLG
                    )
                    .accessibilityLabel("Kode barcode")
                    .accessibilityIdentifier("product-form-barcode")

                Button {
                    focusedField = nil
                    showScan = true
                } label: {
                    Image(systemName: "barcode.viewfinder")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(LumaTheme.onPrimary)
                        .frame(width: 48, height: 48)
                        .background(
                            LumaTheme.primary,
                            in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Scan barcode produk")
            }
        }
    }

    // MARK: - Detail Lainnya (`d07_tambah_edit_produk/code.html:162-192`)

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                focusedField = nil
                showDetails.toggle()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(LumaTheme.primary)
                        .frame(width: 40, height: 40)
                        .background(
                            LumaTheme.background,
                            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Detail lainnya")
                            .font(LumaTheme.titleMD)
                            .foregroundStyle(LumaTheme.navyInk)
                        Text(isEditing ? "Harga modal, kategori, satuan lain" : "Stok awal, harga modal, satuan dus")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                    }

                    Spacer()

                    Image(systemName: showDetails ? "chevron.up" : "chevron.down")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(LumaTheme.primary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("product-form-details-toggle")

            if showDetails {
                Rectangle()
                    .fill(LumaTheme.outlineVariant)
                    .frame(height: 1)

                if isEditing {
                    editDetailsContent
                } else {
                    createDetailsContent
                }
            }
        }
        .padding(LumaTheme.gutterMD)
        .background(
            LumaTheme.surface,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(LumaTheme.outline)
        )
    }

    @ViewBuilder
    private var createDetailsContent: some View {
        HStack(spacing: 10) {
            compactField("Stok awal", helper: nil) {
                TextField("Contoh: 28", text: $openingText)
                    .focused($focusedField, equals: .opening)
                    .keyboardType(.decimalPad)
                    .monospacedDigit()
            }

            compactField("Harga modal (Rp)", helper: nil) {
                TextField("Contoh: 2.950", text: $openingCostText)
                    .focused($focusedField, equals: .openingCost)
                    .keyboardType(.numberPad)
                    .monospacedDigit()
            }
        }

        compactField("Kategori (opsional)", helper: nil) {
            TextField("Contoh: Makanan", text: $category)
                .focused($focusedField, equals: .category)
                .textInputAutocapitalization(.words)
        }

        compactField(
            "Kelipatan jual",
            helper: "Langkah terkecil saat menjual, dalam satuan dasar."
        ) {
            TextField("1", text: $incrementText)
                .focused($focusedField, equals: .increment)
                .keyboardType(.decimalPad)
                .monospacedDigit()
        }

        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(LumaTheme.primary)
            Text("Satuan tambahan (seperti dus) dapat diatur setelah produk disimpan.")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.background,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
        )
    }

    @ViewBuilder
    private var editDetailsContent: some View {
        compactField(
            "Biaya terakhir per \(unitLabel.isEmpty ? "satuan" : unitLabel)",
            helper: locksLastCost
                ? "Mengikuti penerimaan stok terakhir. Untuk mengubahnya, catat penerimaan baru."
                : "Opsional. Kosongkan bila belum diketahui."
        ) {
            TextField("Belum dicatat", text: $lastCostText)
                .focused($focusedField, equals: .lastCost)
                .keyboardType(.numberPad)
                .monospacedDigit()
                .disabled(locksLastCost)
        }

        if let source = product?.costSource {
            Text("Sumber biaya terakhir: \(source.displayName).")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
        }

        compactField("Kategori (opsional)", helper: nil) {
            TextField("Contoh: Minuman", text: $category)
                .focused($focusedField, equals: .category)
                .textInputAutocapitalization(.words)
        }

        compactField(
            "Kelipatan jual",
            helper: locksBaseUnit
                ? "Tidak bisa diubah karena produk sudah punya riwayat stok."
                : "Langkah terkecil saat menjual, dalam satuan dasar."
        ) {
            TextField("1", text: $incrementText)
                .focused($focusedField, equals: .increment)
                .keyboardType(.decimalPad)
                .monospacedDigit()
                .disabled(locksBaseUnit)
        }

        alternativeUnitsRows
    }

    private func compactField<FieldView: View>(
        _ title: String,
        helper: String?,
        @ViewBuilder content: () -> FieldView
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.navyInk)

            content()
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.navyInk)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .glacierCard(
                    background: LumaTheme.surface,
                    borderColor: LumaTheme.outline,
                    radius: LumaTheme.radiusMD
                )

            if let helper {
                Text(helper)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    /// D07: the alternative units of an existing product live inside
    /// "Detail lainnya" (Design Brief D07), added through the same D09 sheet
    /// D08 uses and shown with the `1 dus = 40 bungkus` preview.
    @ViewBuilder
    private var alternativeUnitsRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Satuan lain")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.navyInk)

            let alternativeUnits = units.filter { !$0.isBase }
            if alternativeUnits.isEmpty {
                Text("Belum ada satuan lain. Produk dijual dalam \(unitLabel.isEmpty ? "satuan dasar" : unitLabel).")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            } else {
                ForEach(alternativeUnits) { unit in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(unit.label)
                                .font(LumaTheme.bodyMD.weight(.semibold))
                                .foregroundStyle(LumaTheme.navyInk)
                            if let equivalence = unit.equivalenceText(baseUnitLabel: unitLabel) {
                                Text(equivalence)
                                    .font(LumaTheme.labelSM)
                                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(unit.sellingPrice.map(MoneyDisplay.rupiah) ?? "Tidak dijual")
                            .font(LumaTheme.labelMD)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .monospacedDigit()
                    }
                    .padding(.vertical, 4)
                }
            }

            Button {
                focusedField = nil
                showUnitForm = true
            } label: {
                HStack {
                    Text("Atur satuan tambahan")
                        .font(LumaTheme.labelMD)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(LumaTheme.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(
                    LumaTheme.background,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(product?.isActive != true)
        }
    }

    private func loadUnits() async {
        guard let product else {
            units = []
            return
        }
        units = (try? await catalog.units(productID: product.id)) ?? []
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
        snapshot != initialSnapshotValues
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
