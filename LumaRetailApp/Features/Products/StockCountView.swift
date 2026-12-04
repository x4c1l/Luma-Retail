import SwiftUI
import LumaDomain
import LumaStore

/// D11 Koreksi Stok (Glacier Blue): system balance card, physical count stepper
/// and field with live diff banner, required reason chips + optional note, and
/// sticky bottom CTA.
///
/// Preserves optimistic balance check (`expectedThousandths`): if a sale or
/// receipt landed while open, the store refuses and reloads the new balance.
struct StockCountView: View {
    @ObservedObject var catalog: ProductCatalogModel
    let product: Product
    let onPosted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var countedText: String
    @State private var selectedReasonChip: String?
    @State private var reasonNote: String
    @State private var systemBalance: Quantity?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case counted
        case reasonNote
    }

    private static let reasonPresets = [
        "Rusak",
        "Hilang",
        "Salah hitung",
        "Kedaluwarsa",
    ]

    init(
        catalog: ProductCatalogModel,
        product: Product,
        initialCountedText: String = "",
        initialReasonChip: String? = nil,
        initialReasonNote: String = "",
        onPosted: @escaping () -> Void
    ) {
        self.catalog = catalog
        self.product = product
        self.onPosted = onPosted
        _countedText = State(initialValue: initialCountedText)
        _selectedReasonChip = State(initialValue: initialReasonChip)
        _reasonNote = State(initialValue: initialReasonNote)
    }

    private var baseUnitLabel: String {
        product.baseUnitLabel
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

                        systemBalanceCard
                        physicalCountCard
                        reasonCard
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
            .task { await loadBalance() }
        }
    }

    // MARK: - Header & Footer (`d11_koreksi_stok/code.html`)

    private var header: some View {
        HStack(spacing: 8) {
            GlacierCircleBackButton(accessibilityLabel: "Kembali ke Detail Produk") {
                focusedField = nil
                dismiss()
            }
            .disabled(isSaving)

            Spacer()

            Text("Koreksi Stok")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if focusedField != nil {
                GlacierKeyboardDoneButton(accessibilityIdentifier: "stock-count-done") {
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
                    Text("Simpan koreksi")
                }
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            .disabled(isSaving)
            .accessibilityIdentifier("stock-count-save")
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 12)
            .padding(.bottom, LumaTheme.gutterMD)
        }
        .background(LumaTheme.surface)
    }

    // MARK: - Cards

    private var systemBalanceCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(product.name)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                Text("Saldo sistem saat ini")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }

            Spacer(minLength: 8)

            if let systemBalance {
                Text(ProductFormat.stock(systemBalance, unit: baseUnitLabel))
                    .font(LumaTheme.headlineMD)
                    .foregroundStyle(systemBalance.isNegative ? LumaTheme.warning : LumaTheme.primary)
                    .monospacedDigit()
                    .accessibilityIdentifier("stock-count-system")
            } else {
                ProgressView()
                    .tint(LumaTheme.primary)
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

    private var physicalCountCard: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hasil hitung fisik")
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text("Satuan dasar (\(baseUnitLabel)), nol atau lebih")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button {
                        focusedField = nil
                        stepCount(-1)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(LumaTheme.navyInk)
                            .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                            .background(LumaTheme.background, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Kurangi hasil hitung")

                    TextField(systemBalance?.displayText ?? "0", text: $countedText)
                        .focused($focusedField, equals: .counted)
                        .lumaHeadlineLG()
                        .foregroundStyle(LumaTheme.navyInk)
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .keyboardType(.decimalPad)
                        .frame(minWidth: 48, maxWidth: 68, minHeight: LumaTheme.minimumHitTarget)
                        .background(
                            LumaTheme.surfaceVariant,
                            in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                        )
                        .accessibilityLabel("Hasil hitung fisik")
                        .accessibilityIdentifier("stock-count-field")

                    Button {
                        focusedField = nil
                        stepCount(1)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(LumaTheme.onPrimary)
                            .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                            .background(LumaTheme.primary, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tambah hasil hitung")
                }
            }

            differenceBanner
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
    }

    @ViewBuilder
    private var differenceBanner: some View {
        if let difference {
            let bgColor: Color = difference.isZero
                ? LumaTheme.background
                : (difference.isNegative ? LumaTheme.warningContainer : LumaTheme.successContainer)
            let fgColor: Color = difference.isZero
                ? LumaTheme.navyInk
                : (difference.isNegative ? LumaTheme.onWarningContainer : LumaTheme.onSuccessContainer)

            HStack {
                Text("Selisih stok")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(fgColor)
                Spacer()
                Text(ProductFormat.signed(difference) + " " + baseUnitLabel)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(fgColor)
                    .monospacedDigit()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(bgColor, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("stock-count-difference")
        }
    }

    private var reasonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Alasan koreksi (wajib)")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)

            GlacierFlowLayout(spacing: 8) {
                ForEach(Self.reasonPresets, id: \.self) { reason in
                    let selected = selectedReasonChip == reason
                    Button {
                        focusedField = nil
                        selectedReasonChip = selected ? nil : reason
                    } label: {
                        Text(reason)
                            .font(LumaTheme.labelMD)
                            .foregroundStyle(selected ? LumaTheme.onPrimaryContainer : LumaTheme.navyInk)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 40)
                            .background(
                                Capsule()
                                    .fill(selected ? LumaTheme.primaryContainer : LumaTheme.background)
                            )
                            .frame(minHeight: LumaTheme.minimumHitTarget)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("stock-count-reason-\(reason)")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Catatan tambahan (opsional)")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)

                TextField("Contoh: Kemasan robek di rak", text: $reasonNote, axis: .vertical)
                    .focused($focusedField, equals: .reasonNote)
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .lineLimit(1...3)
                    .submitLabel(.done)
                    .onSubmit { focusedField = nil }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minHeight: 48)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: focusedField == .reasonNote ? LumaTheme.glacierActive : LumaTheme.outline,
                        lineWidth: focusedField == .reasonNote ? 1.5 : 1,
                        radius: LumaTheme.radiusLG
                    )
                    .accessibilityLabel("Catatan alasan koreksi")
                    .accessibilityIdentifier("stock-count-reason")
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

    private func stepCount(_ delta: Int64) {
        let fallback = max(0, systemBalance?.thousandths ?? 0)
        let current = (try? Quantity.parse(countedText))?.thousandths ?? fallback
        let nextThousandths = max(0, current + delta * UnitMath.thousandthsPerUnit)
        countedText = Quantity(thousandths: nextThousandths).displayText
    }

    /// Counted minus system, or `nil` when the field is not a valid
    /// non-negative quantity yet.
    private var difference: Quantity? {
        guard let systemBalance,
              let counted = try? Quantity.parse(countedText),
              !counted.isNegative else { return nil }
        return Quantity(thousandths: counted.thousandths - systemBalance.thousandths)
    }

    private var combinedReason: String {
        let note = reasonNote.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (selectedReasonChip, note.isEmpty) {
        case (let chip?, false):
            return "\(chip) — \(note)"
        case (let chip?, true):
            return chip
        case (nil, false):
            return note
        case (nil, true):
            return ""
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
                        reason: combinedReason,
                        expectedThousandths: systemBalance.thousandths
                    )
                )
                onPosted()
                dismiss()
            } catch StoreError.stockChangedSinceCount {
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
