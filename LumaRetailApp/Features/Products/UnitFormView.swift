import SwiftUI
import LumaDomain
import LumaStore

/// D09 Tambah/Edit satuan: an alternative unit of one product.
///
/// The factor is entered as "how many base units in one of this unit", and the
/// sheet previews it as `1 dus = 40 bungkus` before saving, exactly what the
/// owner will see on D08 and D14. The base unit itself is never edited here;
/// its label and price belong to D07.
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

    init(
        catalog: ProductCatalogModel,
        product: Product,
        unit: ProductUnit?,
        onSaved: @escaping (ProductUnit) -> Void
    ) {
        self.catalog = catalog
        self.product = product
        self.unit = unit
        self.onSaved = onSaved
        _label = State(initialValue: unit?.label ?? "")
        _factorText = State(initialValue: unit?.factor.displayText ?? "")
        _priceText = State(initialValue: ProductFormat.rupiahFieldText(unit?.sellingPrice))
        _barcode = State(initialValue: unit?.barcode ?? "")
    }

    private var isEditing: Bool { unit != nil }

    /// `1 dus = 40 bungkus`, or `nil` while the fields are incomplete.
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
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.amber)
                    }

                    referenceCard

                    labeledField(
                        "Nama satuan",
                        helper: "Contoh: dus, karton, ikat. Maksimal 20 karakter."
                    ) {
                        TextField("dus", text: $label)
                            .textInputAutocapitalization(.never)
                            .accessibilityIdentifier("unit-label")
                    }

                    labeledField(
                        "Isi satuan dasar",
                        helper: "Berapa \(product.baseUnitLabel) dalam satu satuan ini. Contoh: 40."
                    ) {
                        TextField("40", text: $factorText)
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("unit-factor")
                    }

                    if let preview {
                        Text(preview)
                            .font(LumaTheme.body.weight(.semibold))
                            .foregroundStyle(LumaTheme.forest)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                            .accessibilityIdentifier("unit-preview")
                    }

                    labeledField(
                        "Harga per satuan (opsional)",
                        helper: "Kosongkan bila satuan ini hanya untuk hitung stok, bukan untuk dijual. Tanpa harga, satuan tetap bisa dipakai terima stok."
                    ) {
                        TextField("38.000", text: $priceText)
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("unit-price")
                    }

                    labeledField(
                        "Barcode satuan (opsional)",
                        helper: "Kode khusus untuk satuan ini. Tidak boleh sama dengan barcode aktif lain."
                    ) {
                        TextField("Kosongkan bila tidak ada", text: $barcode)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("unit-barcode")
                    }
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle(isEditing ? "Edit satuan" : "Tambah satuan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Simpan") { save() }
                    }
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private var referenceCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(product.name)
                .font(LumaTheme.body.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
            Text("Satuan dasar: \(product.baseUnitLabel) (\(product.baseIncrement.displayText) per langkah jual)")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
            if unit?.isActive == false {
                Text("Satuan ini diarsipkan dan tidak bisa dipakai untuk penjualan baru.")
                    .font(.caption)
                    .foregroundStyle(LumaTheme.amber)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(LumaTheme.sage.opacity(0.5), in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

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

    private func save() {
        guard !isSaving else { return }
        errorMessage = nil

        let draft: UnitDraft
        do {
            // Validate through the store's own rules so the message matches the
            // constraint the write would hit.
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
