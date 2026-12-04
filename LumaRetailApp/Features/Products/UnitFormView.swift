import SwiftUI
import LumaDomain
import LumaStore

/// D09 Satuan Tambahan (Glacier Blue): an alternative unit of one product with
/// live conversion preview (`1 Dus = 40 Bungkus`) and sticky bottom CTA.
///
/// The base unit itself is never edited here; its label and price belong to D07.
struct UnitFormView: View {
    @ObservedObject var catalog: ProductCatalogModel
    /// The product the unit belongs to.
    let product: Product
    /// `nil` creates a unit; a value edits that unit.
    let unit: ProductUnit?
    let onSaved: (ProductUnit) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var label: String
    @State private var factorText: String
    @State private var priceText: String
    @State private var barcode: String
    @State private var isSaving = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case label
        case factor
        case price
        case barcode
    }

    init(
        catalog: ProductCatalogModel,
        product: Product,
        unit: ProductUnit?,
        prefillLabel: String? = nil,
        prefillFactorText: String? = nil,
        prefillPriceText: String? = nil,
        onSaved: @escaping (ProductUnit) -> Void
    ) {
        self.catalog = catalog
        self.product = product
        self.unit = unit
        self.onSaved = onSaved
        _label = State(initialValue: unit?.label ?? prefillLabel ?? "")
        _factorText = State(initialValue: unit?.factor.displayText ?? prefillFactorText ?? "")
        _priceText = State(
            initialValue: unit.map { ProductFormat.rupiahFieldText($0.sellingPrice) }
                ?? (prefillPriceText ?? "")
        )
        _barcode = State(initialValue: unit?.barcode ?? "")
    }

    private var isEditing: Bool { unit != nil }

    /// `1 Dus = 40 Bungkus`, or `nil` while the fields are incomplete.
    private var preview: String? {
        guard let factor = try? Quantity.parse(factorText),
              let amount = UnitMath.equivalenceText(factorThousandths: factor.thousandths) else {
            return nil
        }
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLabel.isEmpty else { return nil }
        return "1 \(trimmedLabel) = \(amount) \(product.baseUnitLabel)"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let errorMessage {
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

                        referenceCard
                        formCard
                        conversionPreviewCard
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
            .interactiveDismissDisabled(isSaving)
        }
    }

    // MARK: - Header & Footer (`d09_satuan_tambahan/code.html`)

    private var header: some View {
        HStack(spacing: 8) {
            GlacierCircleBackButton(accessibilityLabel: "Kembali ke Detail Produk") {
                focusedField = nil
                dismiss()
            }
            .disabled(isSaving)

            Spacer()

            Text(isEditing ? "Edit Satuan" : "Satuan Tambahan")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if focusedField != nil {
                GlacierKeyboardDoneButton(accessibilityIdentifier: "unit-done") {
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
                    Text("Simpan satuan")
                }
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            .disabled(isSaving)
            .accessibilityIdentifier("unit-save")
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 12)
            .padding(.bottom, LumaTheme.gutterMD)
        }
        .background(LumaTheme.surface)
    }

    // MARK: - Cards

    private var referenceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: "shippingbox")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 40, height: 40)
                    .background(
                        LumaTheme.background,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(product.name)
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text("Satuan dasar: \(product.baseUnitLabel) · \(MoneyDisplay.rupiah(product.sellingPrice))")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .monospacedDigit()
                }
            }

            if unit?.isActive == false {
                Text("Satuan ini diarsipkan dan tidak bisa dipakai untuk penjualan baru.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.warning)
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

    private var formCard: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Nama satuan")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.navyInk)

                TextField("Contoh: Dus", text: $label)
                    .focused($focusedField, equals: .label)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .factor }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: focusedField == .label ? LumaTheme.glacierActive : LumaTheme.outline,
                        lineWidth: focusedField == .label ? 1.5 : 1,
                        radius: LumaTheme.radiusLG
                    )
                    .accessibilityLabel("Nama satuan")
                    .accessibilityIdentifier("unit-label")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Isi per satuan (dalam \(product.baseUnitLabel))")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.navyInk)

                TextField("40", text: $factorText)
                    .focused($focusedField, equals: .factor)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .monospacedDigit()
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: focusedField == .factor ? LumaTheme.glacierActive : LumaTheme.outline,
                        lineWidth: focusedField == .factor ? 1.5 : 1,
                        radius: LumaTheme.radiusLG
                    )
                    .accessibilityLabel("Isi satuan dasar")
                    .accessibilityIdentifier("unit-factor")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Harga jual khusus (opsional)")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.navyInk)

                HStack(spacing: 8) {
                    Text("Rp")
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)

                    TextField("Kosongkan jika hanya untuk stok", text: $priceText)
                        .focused($focusedField, equals: .price)
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .monospacedDigit()
                        .keyboardType(.numberPad)
                        .accessibilityLabel("Harga per satuan")
                        .accessibilityIdentifier("unit-price")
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

            VStack(alignment: .leading, spacing: 6) {
                Text("Barcode satuan (opsional)")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.navyInk)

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
                    .accessibilityLabel("Barcode satuan")
                    .accessibilityIdentifier("unit-barcode")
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

    private var conversionPreviewCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LumaTheme.primary)
                .frame(width: 40, height: 40)
                .background(
                    LumaTheme.surface,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(preview ?? "1 \(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "satuan" : label) = ? \(product.baseUnitLabel)")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.onPrimaryContainer)
                    .monospacedDigit()
                    .accessibilityIdentifier("unit-preview")

                Text("Stok otomatis bertambah atau berkurang dalam \(product.baseUnitLabel).")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onPrimaryContainer.opacity(0.85))
            }
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.primaryContainer,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
        )
    }

    // MARK: - Save

    private func save() {
        guard !isSaving else { return }
        errorMessage = nil

        let draft: UnitDraft
        do {
            let factor = try Quantity.parse(factorText)
            let normalized = try ProductValidator.normalizedUnit(
                UnitDraft(
                    id: unit?.id,
                    productID: product.id,
                    label: label,
                    factor: factor,
                    sellingPriceRupiah: try ProductFormat.parseOptionalRupiah(priceText),
                    barcode: barcode
                )
            )
            draft = UnitDraft(
                id: unit?.id,
                productID: product.id,
                label: normalized.label,
                factor: normalized.factor,
                sellingPriceRupiah: normalized.sellingPriceRupiah,
                barcode: normalized.barcode
            )
        } catch {
            errorMessage = StoreErrorMessage.text(for: error, fallback: "Periksa isian satuan.")
            return
        }

        isSaving = true
        Task {
            do {
                let saved: ProductUnit
                if isEditing {
                    saved = try await catalog.updateUnit(draft)
                } else {
                    saved = try await catalog.createUnit(draft)
                }
                onSaved(saved)
                dismiss()
            } catch {
                errorMessage = StoreErrorMessage.text(
                    for: error,
                    fallback: "Satuan gagal disimpan. Coba lagi."
                )
            }
            isSaving = false
        }
    }
}
