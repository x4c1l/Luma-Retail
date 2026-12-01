import SwiftUI
import LumaDomain
import LumaStore

/// D10 Terima stok: satu penerimaan barang untuk satu produk.
///
/// Satuan dan kuantitas di atas, hasil konversinya ke satuan dasar di bawahnya,
/// lalu biaya, supplier, dan catatan opsional. Simpan yang gagal dibuang di
/// dalam store: tidak ada movement setengah jadi yang bisa tampak di layar.
struct StockReceiptView: View {
    @ObservedObject var catalog: ProductCatalogModel
    let product: Product
    let units: [ProductUnit]
    let onPosted: (StockMovement) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var unitID: UUID?
    @State private var quantityText = ""
    @State private var costText = ""
    @State private var supplierText = ""
    @State private var referenceText = ""
    @State private var lastCost: Money?
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var selectedUnit: ProductUnit? {
        units.first { $0.id == unitID }
    }

    private var baseUnitLabel: String {
        product.baseUnitLabel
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
                    Picker("Satuan", selection: $unitID) {
                        ForEach(units) { unit in
                            Text(receiptUnitLabel(unit)).tag(Optional(unit.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("stock-receipt-unit")

                    labeledField(
                        "Jumlah \(selectedUnit?.label ?? "satuan")",
                        helper: selectedUnit?.isBase == false
                            ? "Hanya jumlah bulat, misalnya 1 atau 2."
                            : "Boleh pecahan, misalnya 0,5."
                    ) {
                        TextField("Contoh: 1", text: $quantityText)
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("stock-receipt-quantity")
                    }

                    conversionRow
                } header: {
                    Text("Barang masuk")
                }

                Section {
                    labeledField(
                        "Biaya per \(selectedUnit?.label ?? "satuan")",
                        helper: lastCostHelper
                    ) {
                        TextField("Contoh: 120000", text: $costText)
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("stock-receipt-cost")
                    }

                    labeledField("Supplier", helper: "Opsional.") {
                        TextField("Contoh: CV Sumber Makmur", text: $supplierText)
                            .textInputAutocapitalization(.words)
                    }

                    labeledField("Catatan", helper: "Opsional, misalnya nomor nota.") {
                        TextField("Contoh: Nota 001", text: $referenceText)
                    }
                } header: {
                    Text("Biaya dan sumber")
                } footer: {
                    Text("Biaya disimpan per \(baseUnitLabel), dibulatkan bila tidak habis dibagi.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Terima stok")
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
                            .accessibilityIdentifier("stock-receipt-save")
                    }
                }
            }
            .task {
                if unitID == nil {
                    unitID = units.first?.id
                }
                await loadLastCost()
            }
        }
    }

    private var conversionRow: some View {
        Group {
            if let conversion = convertedBase {
                HStack(alignment: .firstTextBaseline) {
                    Text("Setara")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    Spacer()
                    Text(ProductFormat.stock(conversion, unit: baseUnitLabel))
                        .font(LumaTheme.body.weight(.semibold))
                        .foregroundStyle(LumaTheme.forest)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("stock-receipt-preview")
            } else if quantityText.trimmingCharacters(in: .whitespaces).isEmpty {
                EmptyView()
            } else {
                Label("Jumlah tidak bisa dikonversi ke \(baseUnitLabel).", systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
            }
        }
    }

    /// Base-unit quantity for the typed amount, or `nil` when it is not a
    /// whole number of the selected unit yet.
    private var convertedBase: Quantity? {
        guard let selectedUnit,
              let typed = try? Quantity.parse(quantityText) else { return nil }
        guard let base = try? UnitMath.baseQuantity(
            quantityThousandths: typed.thousandths,
            factorThousandths: selectedUnit.factor.thousandths
        ) else { return nil }
        return Quantity(thousandths: base)
    }

    private var lastCostHelper: String {
        if let lastCost {
            return "Opsional. Kosongkan untuk memakai biaya terakhir \(MoneyDisplay.rupiah(lastCost)) per \(baseUnitLabel)."
        }
        return "Opsional. Kosongkan bila belum diketahui."
    }

    private func receiptUnitLabel(_ unit: ProductUnit) -> String {
        unit.isBase ? "\(unit.label) (dasar)" : unit.label
    }

    private func labeledField(
        _ title: String,
        helper: String? = nil,
        @ViewBuilder field: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
            field()
            if let helper {
                Text(helper)
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.55))
            }
        }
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
            errorMessage = "Pilih satuan dulu."
            return
        }
        let typed: Quantity
        let cost: Int64?
        do {
            typed = try Quantity.parse(quantityText)
            cost = try ProductFormat.parseOptionalRupiah(costText)
        } catch {
            errorMessage = StoreErrorMessage.text(for: error, fallback: "Periksa isian.")
            return
        }

        isSaving = true
        errorMessage = nil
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
                errorMessage = StoreErrorMessage.text(
                    for: error,
                    fallback: "Penerimaan gagal disimpan. Coba lagi."
                )
            }
            isSaving = false
        }
    }
}
