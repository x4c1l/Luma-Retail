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
            case .amount: return "Diskon (Rp)"
            case .percent: return "Diskon (%)"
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
                discountText: MoneyDisplay.rupiah(amount),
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
struct DiscountSheetView: View {
    @ObservedObject var model: DiscountSheetModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var fieldFocused: Bool

    private var preview: DiscountSheetModel.Preview { model.preview }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    subtotalCard
                    kindPicker
                    field
                    previewCard

                    if let errorMessage = model.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.amber)
                    }

                    if model.hasDiscount {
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
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Diskon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") {
                        Task {
                            if await model.save() {
                                dismiss()
                            }
                        }
                    }
                    .accessibilityIdentifier("discount-save")
                    .disabled(model.isSaving || preview.errorText != nil)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Selesai") { fieldFocused = false }
                        .tint(LumaTheme.forest)
                }
            }
        }
    }

    private var subtotalCard: some View {
        HStack {
            Text("Subtotal")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
            Spacer()
            Text(MoneyDisplay.rupiah(model.subtotal))
                .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
        }
        .padding(16)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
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

    private var field: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.kind.fieldLabel)
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
            TextField(model.kind.placeholder, text: $model.text)
                .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                .keyboardType(model.kind == .amount ? .numberPad : .decimalPad)
                .accessibilityIdentifier("discount-amount")
                .focused($fieldFocused)
                .padding(12)
                .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(LumaTheme.ink.opacity(0.15))
                )
            Text("Kosongkan kolom untuk menjual tanpa diskon.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let errorText = preview.errorText {
                Text(errorText)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
            } else {
                if let discountText = preview.discountText {
                    HStack {
                        Text("Diskon")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.7))
                        Spacer()
                        Text(discountText)
                            .font(LumaTheme.helper.monospacedDigit())
                            .foregroundStyle(LumaTheme.ink)
                    }
                }
                if let totalText = preview.totalText {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Total setelah diskon")
                            .font(LumaTheme.body.weight(.semibold))
                            .foregroundStyle(LumaTheme.ink)
                        Spacer()
                        Text(totalText)
                            .font(LumaTheme.sectionTitle.monospacedDigit())
                            .foregroundStyle(LumaTheme.ink)
                    }
                }
                if let totalText = preview.totalText, model.cartIsTaxed {
                    Text("Sudah termasuk PPN \(PercentText.text(basisPoints: model.taxRateBasisPoints))%.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
                if preview.discountText == nil && preview.totalText != nil {
                    Text("Tidak ada diskon pada transaksi ini.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .accessibilityIdentifier("discount-preview")
    }
}
