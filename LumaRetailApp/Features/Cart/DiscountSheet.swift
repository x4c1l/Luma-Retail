import Combine
import Foundation
import LumaDomain
import LumaStore
import SwiftUI

/// D15 Diskon state: one Rp/% choice, one numeric field, a live preview and the
/// clear action.
///
/// The view renders this model and forwards taps. Every number comes from
/// `LumaDomain.Pricing`, the same code the store uses to price the cart, so the
/// preview and the saved total can never disagree.
@MainActor
final class DiscountSheetModel: ObservableObject {
    /// The two ways to state a discount. Picking one replaces the other.
    enum Kind: String, CaseIterable, Identifiable {
        case amount
        case percent

        var id: String { rawValue }

        /// Segmented-control label.
        var label: String {
            switch self {
            case .amount: return "Rp"
            case .percent: return "%"
            }
        }

        var fieldLabel: String {
            switch self {
            case .amount: return "Potongan (Rp)"
            case .percent: return "Potongan (%)"
            }
        }

        var placeholder: String {
            switch self {
            case .amount: return "Contoh: 2.500"
            case .percent: return "Contoh: 10 atau 12,5"
            }
        }
    }

    /// What the field currently means, ready to show under it.
    struct Preview: Equatable {
        /// `nil` when the field is empty or invalid.
        var discountText: String?
        /// Total after the discount and PPN, or `nil` when the field is invalid.
        var totalText: String?
        /// Reason the field cannot be applied, or `nil` when it can.
        var errorText: String?
    }

    @Published var kind: Kind
    @Published var text: String
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?

    private let cart: CartModel

    /// Fills the field from the selection already on the cart.
    init(cart: CartModel) {
        self.cart = cart
        switch cart.discount {
        case .none:
            self.kind = .percent
            self.text = ""
        case .amount(let money):
            self.kind = .amount
            self.text = MoneyDisplay.grouped(Int(money.rupiah))
        case .percent(let basisPoints):
            self.kind = .percent
            self.text = PercentText.text(basisPoints: basisPoints)
        }
    }

    var subtotal: Money { cart.subtotal }
    /// True when a discount already stands on the cart.
    var hasDiscount: Bool { cart.discount != .none }
    /// True when PPN is part of this cart's total.
    var cartIsTaxed: Bool { cart.isTaxed }
    var taxRateBasisPoints: Int { cart.taxRateBasisPoints }

    /// Live preview: the rupiah removed and the total that follows.
    var preview: Preview {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Preview(
                discountText: nil,
                totalText: MoneyDisplay.rupiah(pricedTotal(for: .none)),
                errorText: nil
            )
        }
        do {
            let selection = try selection(from: trimmed)
            let amount = try Pricing.discountAmount(selection, subtotal: cart.subtotal)
            return Preview(
                discountText: MoneyDisplay.rupiah(Money(rupiah: -amount.rupiah)),
                totalText: MoneyDisplay.rupiah(pricedTotal(for: selection)),
                errorText: nil
            )
        } catch {
            return Preview(
                discountText: nil,
                totalText: nil,
                errorText: Self.message(for: error)
            )
        }
    }

    /// Saves the field. Returns true when the sheet can close.
    func save() async -> Bool {
        guard !isSaving else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return await apply(.none)
        }
        let selection: Discount
        do {
            selection = try self.selection(from: trimmed)
        } catch {
            errorMessage = Self.message(for: error)
            return false
        }
        return await apply(selection)
    }

    /// Removes the discount entirely.
    func clear() async -> Bool {
        await apply(.none)
    }

    /// Fills the field with one of the D15 preset amounts. A preset always
    /// states a rupiah amount, so it switches the kind too, exactly like the
    /// Stitch reference switching back to the Rp tab.
    func applyPreset(_ rupiah: Int) {
        kind = .amount
        text = MoneyDisplay.grouped(rupiah)
    }

    private func apply(_ discount: Discount) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        if let message = await cart.applyDiscount(discount) {
            errorMessage = message
            return false
        }
        errorMessage = nil
        return true
    }

    /// Reads the field according to the chosen kind.
    private func selection(from trimmed: String) throws -> Discount {
        switch kind {
        case .amount:
            let rupiah = try Self.amountRupiah(from: trimmed)
            guard rupiah >= 0 else { throw PricingError.negativeDiscount }
            return rupiah == 0 ? .none : .amount(Money(rupiah: rupiah))
        case .percent:
            let basisPoints = try PercentText.basisPoints(from: trimmed)
            return basisPoints == 0 ? .none : .percent(basisPoints: basisPoints)
        }
    }

    /// The total this cart would have with `discount`, priced by domain code.
    private func pricedTotal(for discount: Discount) -> Money {
        let gross = cart.lines.map(\.lineGross)
        do {
            return try Pricing.price(
                lineGross: gross,
                discount: discount,
                taxRateBasisPoints: cart.taxRateBasisPoints
            ).total
        } catch {
            return cart.total
        }
    }

    /// Rupiah field: digits with optional dot thousands separators, no decimals.
    static func amountRupiah(from text: String) throws -> Int64 {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.lowercased().hasPrefix("rp") {
            body = String(body.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        guard !body.isEmpty else { throw PricingError.invalidNumber }
        for separator in [",", " "] where body.contains(separator) {
            throw PricingError.invalidNumber
        }
        let digits = body.replacingOccurrences(of: ".", with: "")
        guard digits.allSatisfy(\.isNumber), let value = Int64(digits) else {
            throw PricingError.invalidNumber
        }
        return value
    }

    /// Indonesian one-liner for a field that cannot be applied.
    static func message(for error: Error) -> String {
        guard let pricingError = error as? PricingError else {
            return "Diskon tidak bisa dipakai."
        }
        switch pricingError {
        case .discountAboveSubtotal:
            return "Diskon tidak boleh melebihi subtotal."
        case .percentOutOfRange, .rateOutOfRange:
            return "Diskon persen harus antara 0 dan 100."
        case .tooManyDecimals:
            return "Maksimal dua angka desimal."
        case .invalidNumber, .invalidSelection:
            return "Masukkan angka diskon."
        case .negativeDiscount, .negativeTaxBase:
            return "Diskon tidak boleh negatif."
        case .overflow:
            return "Nominal diskon terlalu besar."
        }
    }
}

/// D15 · Diskon: pick Rp or %, type the number, read the preview, save or clear.
///
/// Visual contract: `d15_diskon_transaksi` (Glacier Blue). The Rp/% segmented
/// control sits on top, the input card carries the field with its error line
/// and the rupiah presets, the preview card shows Subtotal, Diskon and Total
/// setelah diskon, and the footer applies the selection.
struct DiscountSheetView: View {
    @ObservedObject var model: DiscountSheetModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var fieldFocused: Bool

    private var preview: DiscountSheetModel.Preview { model.preview }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    kindPicker
                    inputCard
                    previewCard

                    if let errorMessage = model.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.error)
                    }

                    if model.hasDiscount {
                        clearButton
                    }
                }
                .padding(16)
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .navigationTitle("Diskon transaksi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Selesai") { fieldFocused = false }
                        .tint(LumaTheme.primary)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                applyButton
            }
        }
    }

    private var kindPicker: some View {
        Picker("Jenis diskon", selection: $model.kind) {
            ForEach(DiscountSheetModel.Kind.allCases) { kind in
                Text(kind.label).tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Jenis diskon")
        .accessibilityIdentifier("discount-kind")
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.kind.fieldLabel)
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.ink)
            TextField(model.kind.placeholder, text: $model.text)
                .font(LumaTheme.headlineMD.monospacedDigit())
                .keyboardType(model.kind == .amount ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 14)
                .frame(minHeight: 52)
                .background(LumaTheme.surface, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD))
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.radiusMD)
                        .stroke(
                            fieldFocused ? LumaTheme.glacierActive : LumaTheme.outline,
                            lineWidth: fieldFocused ? 2 : 1
                        )
                )
                .accessibilityIdentifier("discount-amount")
                .focused($fieldFocused)
            if let errorText = preview.errorText {
                Text(errorText)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.error)
                    .accessibilityIdentifier("discount-error")
            } else {
                Text("Kosongkan kolom untuk menjual tanpa diskon.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
            if model.kind == .amount {
                presets
            }
        }
        .padding(16)
        .glacierCard()
    }

    /// Stitch `d15_diskon_transaksi`: three rupiah presets fill the field.
    /// They never save on their own; the footer applies the value.
    private var presets: some View {
        HStack(spacing: 8) {
            presetButton(1_000, "Rp1.000")
            presetButton(1_500, "Rp1.500")
            presetButton(2_500, "Rp2.500")
        }
    }

    private func presetButton(_ value: Int, _ title: String) -> some View {
        Button {
            model.applyPreset(value)
        } label: {
            Text(title)
                .font(LumaTheme.labelMD.monospacedDigit())
                .foregroundStyle(LumaTheme.onPrimaryContainer)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    LumaTheme.primaryContainer,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM)
                )
        }
        .buttonStyle(.plain)
        .disabled(model.isSaving)
        .accessibilityIdentifier("discount-preset-\(value)")
    }

    /// Stitch `d15_diskon_transaksi` preview: Subtotal, the discount in the
    /// error red, and the total after it. The PPN note appears only while PPN
    /// is active, and states that PPN is computed from the discounted total.
    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pratinjau hitungan")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)

            HStack {
                Text("Subtotal")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                Spacer()
                Text(MoneyDisplay.rupiah(model.subtotal))
                    .font(LumaTheme.bodyMD.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
            }

            if preview.errorText != nil {
                Text("Perbaiki kolom diskon untuk melihat total.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            } else {
                if let discountText = preview.discountText {
                    HStack {
                        Text("Diskon")
                            .font(LumaTheme.bodyMD)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                        Spacer()
                        Text(discountText)
                            .font(LumaTheme.bodyMD.monospacedDigit())
                            .foregroundStyle(LumaTheme.error)
                    }
                }
                if let totalText = preview.totalText {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Total setelah diskon")
                            .font(LumaTheme.titleMD)
                            .foregroundStyle(LumaTheme.ink)
                        Spacer()
                        Text(totalText)
                            .font(LumaTheme.headlineMD.monospacedDigit())
                            .foregroundStyle(LumaTheme.ink)
                    }
                    .padding(.top, 2)
                }
                if model.cartIsTaxed {
                    Text("PPN \(PercentText.text(basisPoints: model.taxRateBasisPoints))% dihitung dari total setelah diskon.")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                }
                if preview.discountText == nil && preview.totalText != nil {
                    Text("Tidak ada diskon pada transaksi ini.")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
        .accessibilityIdentifier("discount-preview")
    }

    private var clearButton: some View {
        Button(role: .destructive) {
            Task {
                if await model.clear() {
                    dismiss()
                }
            }
        } label: {
            Label("Hapus diskon", systemImage: "trash")
                .font(LumaTheme.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
        }
        .buttonStyle(.bordered)
        .disabled(model.isSaving)
    }

    /// The Stitch footer CTA. The identifier stays `discount-save`, the same
    /// one the keyboard-era toolbar button carried.
    private var applyButton: some View {
        Button {
            Task {
                if await model.save() {
                    dismiss()
                }
            }
        } label: {
            Text("Terapkan diskon")
        }
        .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: 52))
        .disabled(model.isSaving || preview.errorText != nil)
        .accessibilityIdentifier("discount-save")
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(LumaTheme.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
        }
    }
}
