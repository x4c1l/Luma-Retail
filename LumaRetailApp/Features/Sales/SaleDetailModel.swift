import Combine
import Foundation
import LumaDomain
import LumaStore

/// D18 state for one sale: the stored facts, preset/custom void reasons, and
/// the atomic full-void call (`SAL-06`).
///
/// Nothing here recomputes money, and no cash-received or change figure exists
/// (Patra product decision seq 12508). The total shown is the total stored at
/// checkout, and a void flips the status while returning stock once. Every
/// figure D18 prints comes from `store.sale(id:)`.
@MainActor
final class SaleDetailModel: ObservableObject {
    /// Preset reason chips shown in Stitch `d18_detail_penjualan/code.html:160-164`.
    static let presetVoidReasons: [String] = [
        "Salah input",
        "Pelanggan batal",
        "Barang kosong"
    ]

    @Published private(set) var sale: Sale?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published var voidReason = "" {
        didSet {
            if voidErrorMessage != nil, oldValue != voidReason {
                voidErrorMessage = nil
            }
        }
    }
    @Published private(set) var isVoiding = false
    @Published private(set) var voidErrorMessage: String?

    private let store: any SaleStore
    private let saleID: UUID
    /// One key per cancellation attempt. A retry after a failed write reuses it,
    /// so a void that actually landed comes back as the recorded void instead of
    /// a second cancellation.
    private var operationKey = UUID()

    init(store: any SaleStore, saleID: UUID) {
        self.store = store
        self.saleID = saleID
    }

    var trimmedVoidReason: String {
        voidReason.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True only for a paid sale with a reason that survives trimming.
    var canConfirmVoid: Bool {
        guard !isVoiding, sale?.status == .paid else { return false }
        return !trimmedVoidReason.isEmpty
    }

    var isVoided: Bool {
        sale?.isVoided ?? false
    }

    /// Selects a Stitch preset reason chip (or clears error notice on change).
    func selectPresetReason(_ reason: String) {
        guard !isVoiding, sale?.status == .paid else { return }
        voidReason = reason
    }

    /// Status pill text in the Deep Glacier hero (`d18_detail_penjualan/code.html:125`).
    var heroStatusBadgeText: String {
        guard let sale else { return "" }
        let methodName = sale.payment.method?.displayName ?? "Tanpa pembayaran"
        return sale.isVoided ? "\(methodName) · Batal" : "\(methodName) · Lunas"
    }

    /// Plain-language stock summary: what the sale took out, per line.
    var stockReturnSummary: String {
        guard let sale else { return "" }
        return Self.stockSummary(for: sale)
    }

    static func stockSummary(for sale: Sale) -> String {
        sale.lines
            .map { "\($0.displayQuantity.displayText) \($0.unitLabel) \($0.productName)" }
            .joined(separator: ", ")
    }

    /// Owner-managed outside-app money guidance (`SAL-06`, `d18_detail_penjualan/code.html:168`).
    /// Never invents cash-received or change calculations (seq 12508).
    var voidWarningGuidanceText: String {
        guard let sale else { return "" }
        return Self.voidGuidance(for: sale)
    }

    static func voidGuidance(for sale: Sale) -> String {
        let stock = stockSummary(for: sale)
        let amountText = MoneyDisplay.rupiah(sale.payment.amount)
        switch sale.payment.method {
        case .cash:
            return "Stok barang (\(stock)) dikembalikan otomatis. Kembalikan uang tunai \(amountText) ke pembeli secara manual."
        case .qris:
            return "Stok barang (\(stock)) dikembalikan otomatis. Penyelesaian dana QRIS \(amountText) dilakukan di luar aplikasi."
        case nil:
            return "Stok barang (\(stock)) dikembalikan otomatis. Tidak ada uang berpindah pada transaksi tanpa pembayaran ini."
        }
    }

    func load() async {
        isLoading = sale == nil
        defer { isLoading = false }
        do {
            let found = try await store.sale(id: saleID)
            sale = found
            errorMessage = found == nil
                ? "Penjualan tidak ditemukan di perangkat ini."
                : nil
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Detail penjualan gagal dimuat. Coba lagi."
            )
        }
    }

    /// Voids the sale and returns true when the store confirms it is voided.
    func confirmVoid() async -> Bool {
        guard canConfirmVoid else { return false }
        isVoiding = true
        defer { isVoiding = false }
        do {
            sale = try await store.voidSale(
                VoidSaleRequest(
                    saleID: saleID,
                    operationKey: operationKey,
                    reason: trimmedVoidReason
                )
            )
            voidReason = ""
            voidErrorMessage = nil
            // The next cancellation of another sale starts from a fresh key.
            operationKey = UUID()
            return true
        } catch {
            voidErrorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Pembatalan gagal disimpan. Coba lagi."
            )
            // A retry may have landed before the error was reported. Re-reading
            // keeps the screen honest instead of offering the button again.
            await load()
            return false
        }
    }

    func receiptModel() -> ReceiptModel {
        ReceiptModel(store: store, saleID: saleID, initial: sale)
    }
}
