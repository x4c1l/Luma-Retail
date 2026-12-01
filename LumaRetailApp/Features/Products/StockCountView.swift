import SwiftUI
import LumaDomain
import LumaStore

/// D11 Koreksi stok: stock count against the recorded system balance.
///
/// The system balance sits on top, the counted balance and the difference
/// preview below it, then the required reason. The balance the sheet opened
/// with travels with the save; if a sale or a receipt landed meanwhile the
/// store refuses and this sheet reloads the new balance for a recount instead
/// of silently overwriting it.
struct StockCountView: View {
    @ObservedObject var catalog: ProductCatalogModel
    let product: Product
    let onPosted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var countedText = ""
    @State private var reasonText = ""
    @State private var systemBalance: Quantity?
    @State private var isSaving = false
    @State private var errorMessage: String?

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
                    HStack(alignment: .firstTextBaseline) {
                        Text("Saldo sistem")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.6))
                        Spacer()
                        if let systemBalance {
                            Text(ProductFormat.stock(systemBalance, unit: baseUnitLabel))
                                .font(LumaTheme.body.weight(.semibold))
                                .foregroundStyle(
                                    systemBalance.isNegative ? LumaTheme.amber : LumaTheme.ink
                                )
                                .accessibilityIdentifier("stock-count-system")
                        } else {
                            ProgressView()
                        }
                    }

                    labeledField("Hasil hitung", helper: "Satuan dasar, nol atau lebih.") {
                        TextField("Contoh: 8", text: $countedText)
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("stock-count-field")
                    }

                    differenceRow
                } header: {
                    Text("Hitung ulang")
                }

                Section {
                    labeledField("Alasan", helper: "Wajib, untuk riwayat stok.") {
                        TextField("Contoh: barang rusak", text: $reasonText, axis: .vertical)
                            .lineLimit(2...4)
                            .accessibilityIdentifier("stock-count-reason")
                    }
                } header: {
                    Text("Alasan koreksi")
                }
            }
            .scrollContentBackground(.hidden)
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Koreksi stok")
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
                            .accessibilityIdentifier("stock-count-save")
                    }
                }
            }
            .task { await loadBalance() }
        }
    }

    @ViewBuilder
    private var differenceRow: some View {
        if let difference {
            HStack(alignment: .firstTextBaseline) {
                Text("Selisih")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
                Spacer()
                Text(ProductFormat.signed(difference) + " " + baseUnitLabel)
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(difference.isZero ? LumaTheme.ink.opacity(0.6) : LumaTheme.amber)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("stock-count-difference")
        }
    }

    /// Counted minus system, or `nil` when the field is not a valid
    /// non-negative quantity yet.
    private var difference: Quantity? {
        guard let systemBalance,
              let counted = try? Quantity.parse(countedText),
              !counted.isNegative else { return nil }
        return Quantity(thousandths: counted.thousandths - systemBalance.thousandths)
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

    private func loadBalance() async {
        do {
            let found = try await catalog.product(id: product.id)
            systemBalance = found?.balance ?? .zero
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Saldo gagal dimuat. Coba lagi."
            )
        }
    }

    private func save() {
        guard !isSaving, let systemBalance else { return }
        let counted: Quantity
        do {
            counted = try Quantity.parse(countedText)
            guard !counted.isNegative else {
                throw StoreError.invalidValue("Saldo hasil hitung tidak boleh negatif.")
            }
        } catch {
            errorMessage = StoreErrorMessage.text(for: error, fallback: "Periksa isian.")
            return
        }

        isSaving = true
        errorMessage = nil
        Task {
            do {
                _ = try await catalog.correctStockCount(
                    StockCountRequest(
                        productID: product.id,
                        countedThousandths: counted.thousandths,
                        reason: reasonText,
                        expectedThousandths: systemBalance.thousandths
                    )
                )
                onPosted()
                dismiss()
            } catch StoreError.stockChangedSinceCount {
                // A sale or a receipt landed while the sheet was open. Show
                // the fresh balance and keep the sheet open for a recount.
                errorMessage = StoreErrorMessage.text(
                    for: StoreError.stockChangedSinceCount,
                    fallback: "Saldo berubah. Periksa saldo terbaru lalu hitung ulang."
                )
                await loadBalance()
            } catch {
                errorMessage = StoreErrorMessage.text(
                    for: error,
                    fallback: "Koreksi gagal disimpan. Coba lagi."
                )
            }
            isSaving = false
        }
    }
}
