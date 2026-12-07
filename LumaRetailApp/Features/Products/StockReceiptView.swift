import SwiftUI
import LumaDomain
import LumaStore

/// D10 Tambah / Terima Stok (Glacier Blue): product context card, unit selector
/// pills + stepper/editable quantity, live projected stock card, optional buying
/// cost and supplier/note, and sticky bottom CTA.
struct StockReceiptView: View {
    @ObservedObject var catalog: ProductCatalogModel
    let product: Product
    let units: [ProductUnit]
    let onPosted: (StockMovement) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var unitID: UUID?
    @State private var quantityText: String
    @State private var costText: String
    @State private var supplierText: String
    @State private var referenceText = ""
    @State private var lastCost: Money?
    @State private var isSaving = false
    @State private var banner = StockReceiptBannerState()
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case quantity
        case cost
        case supplier
        case reference
    }

    init(
        catalog: ProductCatalogModel,
        product: Product,
        units: [ProductUnit],
        initialUnitID: UUID? = nil,
        initialQuantityText: String = "",
        initialCostText: String = "",
        initialSupplierText: String = "",
        onPosted: @escaping (StockMovement) -> Void
    ) {
        self.catalog = catalog
        self.product = product
        self.units = units
        self.onPosted = onPosted
        _unitID = State(initialValue: initialUnitID)
        _quantityText = State(initialValue: initialQuantityText)
        _costText = State(initialValue: initialCostText)
        _supplierText = State(initialValue: initialSupplierText)
    }

    private var selectedUnit: ProductUnit? {
        units.first { $0.id == unitID }
    }

    private var baseUnitLabel: String {
        product.baseUnitLabel
    }

    private var primaryAlternativeUnit: ProductUnit? {
        units.first { !$0.isBase }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let errorMessage = banner.message {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(LumaTheme.warning)
                                Text(errorMessage)
                                    .font(LumaTheme.bodyMD)
                                    .foregroundStyle(LumaTheme.onWarningContainer)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glacierCard(
                                background: LumaTheme.warningContainer,
                                borderColor: LumaTheme.warning.opacity(0.25),
                                radius: LumaTheme.radiusLG
                            )
                        }

                        productContextCard
                        unitAndQuantityCard
                        conversionResultCard
                        optionalPurchaseCard
                    }
                    .padding(.horizontal, LumaTheme.gutterMD)
                    .padding(.top, 8)
                    // Keyboard clearance while a field is focused (D03
                    // mitigation); unfocused layout is unchanged.
                    .padding(.bottom, focusedField == nil ? LumaTheme.gutterLG : 80)
                }
                .background(LumaTheme.background)

                if focusedField == nil {
                    stickyFooter
                }
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: quantityText) { _, newValue in
                banner.updateForInputChange(
                    quantityText: newValue,
                    selectedUnit: selectedUnit,
                    baseIncrement: product.baseIncrement
                )
            }
            .onChange(of: unitID) { _, newUnitID in
                banner.updateForInputChange(
                    quantityText: quantityText,
                    selectedUnit: units.first { $0.id == newUnitID },
                    baseIncrement: product.baseIncrement
                )
            }
            .task {
                if unitID == nil {
                    unitID = units.first?.id
                }
                await loadLastCost()
            }
        }
    }

    // MARK: - Header & Footer (`d10_tambah_stok/code.html`)

    private var header: some View {
        HStack(spacing: 8) {
            GlacierCircleBackButton(accessibilityLabel: "Kembali ke Detail Produk") {
                focusedField = nil
                dismiss()
            }
            .disabled(isSaving)

            Spacer()

            Text("Tambah Stok")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if focusedField != nil {
                GlacierKeyboardDoneButton(accessibilityIdentifier: "stock-receipt-done") {
                    focusedField = nil
                }
            } else {
                Spacer()
                    .frame(width: LumaTheme.minimumHitTarget)
            }
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, 12)
        .padding(.bottom, 10)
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
                    Text("Simpan stok masuk")
                }
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            .disabled(isSaving)
            .accessibilityIdentifier("stock-receipt-save")
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 12)
            .padding(.bottom, LumaTheme.gutterMD)
        }
        .background(LumaTheme.surface)
    }

    // MARK: - Cards

    private var productContextCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(product.name)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                Text("Stok sekarang: \(ProductFormat.stock(product.balance, unit: baseUnitLabel))")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .monospacedDigit()
            }

            Spacer(minLength: 8)

            if let alt = primaryAlternativeUnit,
               let amount = UnitMath.equivalenceText(factorThousandths: alt.factor.thousandths) {
                Text("1 \(alt.label) = \(amount)")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(LumaTheme.background, in: Capsule())
            }
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
    }

    private var unitAndQuantityCard: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Satuan masuk")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.navyInk)

                let columns = [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                ]
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(units) { unit in
                        let selected = unit.id == unitID
                        Button {
                            focusedField = nil
                            unitID = unit.id
                        } label: {
                            Text(unitPillLabel(unit))
                                .font(LumaTheme.labelMD)
                                .foregroundStyle(selected ? LumaTheme.onPrimaryContainer : LumaTheme.navyInk)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                                .background(
                                    selected ? LumaTheme.primaryContainer : LumaTheme.background,
                                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("stock-receipt-unit-\(unit.label)")
                    }
                }
                .accessibilityIdentifier("stock-receipt-unit")
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Jumlah masuk")
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text(
                        selectedUnit?.isBase == false
                            ? "Jumlah bulat \(selectedUnit?.label ?? "satuan")"
                            : "Boleh pecahan, mis. 0,5"
                    )
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button {
                        focusedField = nil
                        stepQuantity(-1)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(LumaTheme.navyInk)
                            .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                            .background(LumaTheme.background, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Kurangi jumlah")

                    TextField("1", text: $quantityText)
                        .focused($focusedField, equals: .quantity)
                        .font(LumaTheme.headlineMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .keyboardType(.decimalPad)
                        .frame(minWidth: 44, maxWidth: 64, minHeight: LumaTheme.minimumHitTarget)
                        .background(
                            LumaTheme.surfaceVariant,
                            in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                        )
                        .accessibilityLabel("Jumlah \(selectedUnit?.label ?? "satuan")")
                        .accessibilityIdentifier("stock-receipt-quantity")

                    Button {
                        focusedField = nil
                        stepQuantity(1)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(LumaTheme.onPrimary)
                            .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                            .background(LumaTheme.primary, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tambah jumlah")
                }
            }
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
    }

    private var conversionResultCard: some View {
        let isInvalid = !quantityText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && convertedBase == nil
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Perkiraan stok akhir")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(isInvalid ? LumaTheme.onWarningContainer : LumaTheme.onPrimaryContainer)

                if let conversion = convertedBase {
                    let projected = Quantity(thousandths: product.balance.thousandths + conversion.thousandths)
                    Text("\(product.balance.displayText) + \(conversion.displayText) = \(projected.displayText) \(baseUnitLabel)")
                        .font(LumaTheme.headlineMD)
                        .foregroundStyle(LumaTheme.onPrimaryContainer)
                        .monospacedDigit()
                        .accessibilityIdentifier("stock-receipt-preview")
                } else if isInvalid {
                    Text("Jumlah tidak bisa dikonversi ke \(baseUnitLabel).")
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.onWarningContainer)
                } else {
                    Text("\(ProductFormat.stock(product.balance, unit: baseUnitLabel)) (isi jumlah masuk)")
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.onPrimaryContainer.opacity(0.8))
                        .monospacedDigit()
                }
            }

            Spacer(minLength: 8)

            Image(systemName: isInvalid ? "exclamationmark.triangle" : "chart.line.uptrend.xyaxis")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isInvalid ? LumaTheme.warning : LumaTheme.primary)
                .accessibilityHidden(true)
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isInvalid ? LumaTheme.warningContainer : LumaTheme.primaryContainer,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
        )
    }

    private var optionalPurchaseCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Harga beli (opsional)")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.navyInk)

                HStack(spacing: 8) {
                    Text("Rp")
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)

                    TextField("118.000", text: $costText)
                        .focused($focusedField, equals: .cost)
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .monospacedDigit()
                        .keyboardType(.numberPad)
                        .accessibilityLabel("Biaya per \(selectedUnit?.label ?? "satuan")")
                        .accessibilityIdentifier("stock-receipt-cost")
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .glacierCard(
                    background: LumaTheme.surface,
                    borderColor: focusedField == .cost ? LumaTheme.glacierActive : LumaTheme.outline,
                    lineWidth: focusedField == .cost ? 1.5 : 1,
                    radius: LumaTheme.radiusLG
                )

                Text(lastCostHelper)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Pemasok / catatan (opsional)")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.navyInk)

                TextField("Contoh: Agen Sumber Jaya", text: $supplierText)
                    .focused($focusedField, equals: .supplier)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .reference }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: focusedField == .supplier ? LumaTheme.glacierActive : LumaTheme.outline,
                        lineWidth: focusedField == .supplier ? 1.5 : 1,
                        radius: LumaTheme.radiusLG
                    )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Nomor nota / referensi (opsional)")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)

                TextField("Contoh: Nota 001", text: $referenceText)
                    .focused($focusedField, equals: .reference)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .submitLabel(.done)
                    .onSubmit { focusedField = nil }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: focusedField == .reference ? LumaTheme.glacierActive : LumaTheme.outline,
                        lineWidth: focusedField == .reference ? 1.5 : 1,
                        radius: LumaTheme.radiusMD
                    )
            }
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
    }

    // MARK: - Helpers & Save

    private func unitPillLabel(_ unit: ProductUnit) -> String {
        if !unit.isBase, let amount = UnitMath.equivalenceText(factorThousandths: unit.factor.thousandths) {
            return "\(unit.label.capitalized) (\(amount) \(baseUnitLabel))"
        }
        return unit.label.capitalized
    }

    private func stepQuantity(_ delta: Int64) {
        let current = (try? Quantity.parse(quantityText))?.thousandths ?? 0
        let nextThousandths = max(UnitMath.thousandthsPerUnit, current + delta * UnitMath.thousandthsPerUnit)
        quantityText = Quantity(thousandths: nextThousandths).displayText
    }

    /// Validated base-unit quantity for the typed amount, or `nil` when empty or
    /// rejected by the selected unit's receipt rules.
    private var convertedBase: Quantity? {
        StockReceiptBannerState.validatedBaseQuantity(
            quantityText: quantityText,
            selectedUnit: selectedUnit,
            baseIncrement: product.baseIncrement
        )
    }

    private var lastCostHelper: String {
        if let lastCost {
            return "Kosongkan untuk memakai biaya terakhir \(MoneyDisplay.rupiah(lastCost)) per \(baseUnitLabel)."
        }
        return "Biaya disimpan per \(baseUnitLabel), dibulatkan bila tidak habis dibagi."
    }

    private func loadLastCost() async {
        do {
            lastCost = try await catalog.lastReceiptCost(productID: product.id)
        } catch {
            lastCost = nil
        }
    }

    private func save() {
        guard !isSaving else { return }
        guard let selectedUnit else {
            banner.setOther("Pilih satuan dulu.")
            return
        }
        let rawQuantity = quantityText
        let typed: Quantity
        do {
            typed = try Quantity.parse(rawQuantity)
        } catch {
            let message = StoreErrorMessage.text(for: error, fallback: "Periksa isian.")
            banner.recordQuantityParseFailure(message, rawQuantityText: rawQuantity)
            return
        }
        let cost: Int64?
        do {
            cost = try ProductFormat.parseOptionalRupiah(costText)
        } catch {
            banner.setOther(StoreErrorMessage.text(for: error, fallback: "Periksa isian."))
            return
        }

        let activeProduct = product.isActive
        let baseIncrement = product.baseIncrement
        isSaving = true
        banner.clear()
        Task {
            do {
                let movement = try await catalog.receiveStock(
                    StockReceiptRequest(
                        productID: product.id,
                        unitID: selectedUnit.id,
                        quantityThousandths: typed.thousandths,
                        costPerUnitRupiah: cost,
                        supplier: supplierText,
                        sourceReference: referenceText
                    )
                )
                onPosted(movement)
                dismiss()
            } catch {
                banner.recordReceiveFailure(
                    error,
                    fallback: "Penerimaan gagal disimpan. Coba lagi.",
                    submittedQuantityText: rawQuantity,
                    selectedUnit: selectedUnit,
                    isProductActive: activeProduct,
                    baseIncrement: baseIncrement
                )
            }
            isSaving = false
        }
    }
}

/// Tracks D10 banner error origin so:
/// - an empty-quantity warning clears once the quantity field is no longer empty,
/// - a submitted invalid-quantity warning clears once the quantity becomes valid
///   for the selected unit, and
/// - unrelated failures (missing unit, buying-cost parse errors, archived
///   product/unit, supplier/reference limits, or SQLite errors) remain intact.
struct StockReceiptBannerState: Equatable {
    private enum Kind: Equatable {
        case emptyQuantity
        case invalidQuantity
        case other
    }

    private(set) var message: String?
    private var kind: Kind?

    mutating func setEmptyQuantity(_ text: String) {
        message = text
        kind = .emptyQuantity
    }

    mutating func setInvalidQuantity(_ text: String) {
        message = text
        kind = .invalidQuantity
    }

    mutating func setOther(_ text: String) {
        message = text
        kind = .other
    }

    mutating func clear() {
        message = nil
        kind = nil
    }

    mutating func recordQuantityParseFailure(_ text: String, rawQuantityText: String) {
        if rawQuantityText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setEmptyQuantity(text)
        } else {
            setInvalidQuantity(text)
        }
    }

    mutating func recordReceiveFailure(
        _ error: Error,
        fallback: String,
        submittedQuantityText: String,
        selectedUnit: ProductUnit,
        isProductActive: Bool,
        baseIncrement: Quantity
    ) {
        let text = StoreErrorMessage.text(for: error, fallback: fallback)
        let quantityRejected = Self.validatedBaseQuantity(
            quantityText: submittedQuantityText,
            selectedUnit: selectedUnit,
            baseIncrement: baseIncrement
        ) == nil
        if let storeError = error as? StoreError,
           case .invalidValue(let reason) = storeError,
           isProductActive,
           selectedUnit.isActive,
           !reason.lowercased().contains("arsip"),
           quantityRejected {
            setInvalidQuantity(text)
        } else {
            setOther(text)
        }
    }

    mutating func updateForInputChange(
        quantityText: String,
        selectedUnit: ProductUnit?,
        baseIncrement: Quantity
    ) {
        switch kind {
        case .emptyQuantity:
            if !quantityText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                clear()
            }
        case .invalidQuantity:
            if Self.validatedBaseQuantity(
                quantityText: quantityText,
                selectedUnit: selectedUnit,
                baseIncrement: baseIncrement
            ) != nil {
                clear()
            }
        case .other, nil:
            break
        }
    }

    static func validatedBaseQuantity(
        quantityText: String,
        selectedUnit: ProductUnit?,
        baseIncrement: Quantity
    ) -> Quantity? {
        guard let selectedUnit,
              let typed = try? Quantity.parse(quantityText) else {
            return nil
        }
        let rule = UnitMath.Rule(
            factorThousandths: selectedUnit.factor.thousandths,
            isBase: selectedUnit.isBase,
            baseIncrementThousandths: baseIncrement.thousandths
        )
        guard let base = try? UnitMath.validatedQuantity(typed.thousandths, rule: rule),
              base <= Quantity.maximumMagnitude else {
            return nil
        }
        return Quantity(thousandths: base)
    }
}
