import Combine
import Foundation
import LumaDomain
import LumaStore

/// Where a scan happens (D12, Technical Requirements §5). The context is
/// explicit so the same camera can add a unit, open a product or fill a field.
enum ScanMode: Equatable {
    /// D14: a match adds one base increment to the open cart.
    case sale
    /// D06: a match opens the product.
    case lookup
    /// D07: a match fills the barcode field.
    case capture

    /// The modes that read the catalog. A capture answers before any lookup,
    /// so `apply` cannot be asked for one: the type says so instead of a dead
    /// branch in the switch (LR-3.2 Bagian C).
    enum CatalogMode: Equatable {
        case sale
        case lookup
    }

    var catalogMode: CatalogMode? {
        switch self {
        case .sale: return .sale
        case .lookup: return .lookup
        case .capture: return nil
        }
    }

    var title: String {
        switch self {
        case .sale: return "Scan untuk jual"
        case .lookup: return "Scan untuk mencari"
        case .capture: return "Scan untuk isi kode"
        }
    }

    var helper: String {
        switch self {
        case .sale: return "Arahkan kamera ke barcode. Satu scan menambah satu unit ke keranjang."
        case .lookup: return "Arahkan kamera ke barcode untuk membuka produk yang cocok."
        case .capture: return "Arahkan kamera ke barcode untuk mengisi kolom barcode."
        }
    }
}

/// D12 scan state and every decision behind it.
///
/// The view only renders this state and forwards camera callbacks; the code
/// decision itself sits in `LumaDomain` (`BarcodeText`, `ScanDeduplicator`) and
/// in `BarcodeStore`, so it is exercised on Linux without a camera.
@MainActor
final class ScanModel: ObservableObject {
    /// What the screen shows after a code arrives.
    enum Outcome: Equatable {
        case idle
        /// Sale mode: one increment was added to the cart.
        case added(
            name: String,
            quantityText: String,
            unitLabel: String,
            cartQuantityText: String,
            cartLineCount: Int
        )
        /// Lookup mode: the product exists and should be opened.
        case matched(productID: UUID, name: String)
        /// Capture mode: the code goes into the form field.
        case captured(code: String)
        /// No product holds the code.
        case unknown(code: String)
        /// The code belongs to an archived product.
        case archived(name: String)
        /// The text cannot be a code.
        case invalid(message: String)
    }

    @Published private(set) var outcome: Outcome = .idle
    @Published var manualCode = ""
    @Published private(set) var isWorking = false
    @Published private(set) var errorMessage: String?

    private let store: any BarcodeStore
    private let cart: CartModel?
    private let mode: ScanMode
    private let clock: () -> TimeInterval
    private var gate: ScanDeduplicator

    init(
        store: any BarcodeStore,
        mode: ScanMode,
        cart: CartModel? = nil,
        cooldown: TimeInterval = 2,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.store = store
        self.mode = mode
        self.cart = cart
        self.clock = clock
        self.gate = ScanDeduplicator(absenceWindow: cooldown)
    }

    var modeTitle: String { mode.title }
    var modeHelper: String { mode.helper }

    /// One camera callback. Repeated detections of a code already acted on are
    /// dropped until it leaves the frame for the cooldown.
    func handleDetection(_ codes: [String]) {
        guard !isWorking else { return }
        guard let code = gate.record(codes, at: clock()) else { return }
        if mode.catalogMode != nil {
            isWorking = true
        }
        Task { await resolve(code, fromCamera: true) }
    }

    /// The manual field. Bypasses the camera dedupe: the owner asked for this
    /// code on purpose.
    func submitManualCode() async {
        guard let code = BarcodeText.normalize(manualCode) else {
            outcome = .invalid(message: "Kode tidak bisa dibaca. Periksa lagi, tanpa spasi.")
            return
        }
        manualCode = ""
        await resolve(code, fromCamera: false)
    }

    /// Clears the last result so the next scan starts from a clean banner.
    /// Rearms the dedupe too: the owner explicitly asked to scan again.
    func scanAgain() {
        gate.reset()
        outcome = .idle
        errorMessage = nil
        manualCode = ""
    }

    /// Called when the view closes: the next session starts fresh.
    func finish() {
        gate.reset()
    }

    private func resolve(_ code: String, fromCamera: Bool) async {
        guard let catalogMode = mode.catalogMode else {
            // Capture returns the text to the form; no catalog read is needed.
            isWorking = false
            outcome = .captured(code: code)
            errorMessage = nil
            return
        }

        if !fromCamera && isWorking {
            return
        }
        isWorking = true
        defer { isWorking = false }

        do {
            let match = try await store.matchBarcode(code)
            switch match {
            case .active(let product):
                await apply(match: product, mode: catalogMode)
            case .archived(let product):
                outcome = .archived(name: product.name)
                errorMessage = nil
            case .unknown:
                outcome = .unknown(code: code)
                errorMessage = nil
            }
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Kode gagal diperiksa. Coba lagi."
            )
            if !fromCamera {
                outcome = .invalid(message: errorMessage ?? "Kode gagal diperiksa.")
            }
        }
    }

    private func apply(match product: ProductSummary, mode: ScanMode.CatalogMode) async {
        switch mode {
        case .sale:
            guard let cart else {
                outcome = .invalid(message: "Keranjang belum siap.")
                return
            }
            if let message = await cart.addScan(product) {
                outcome = .invalid(message: message)
                errorMessage = message
                return
            }
            errorMessage = nil
            let cartQuantityText = cart.draft.lines
                .first { $0.productID == product.id && $0.factor.thousandths == 1_000 }?
                .quantity.displayText ?? product.baseIncrement.displayText
            outcome = .added(
                name: product.name,
                quantityText: product.baseIncrement.displayText,
                unitLabel: product.baseUnitLabel,
                cartQuantityText: cartQuantityText,
                cartLineCount: cart.draft.lines.count
            )
        case .lookup:
            errorMessage = nil
            outcome = .matched(productID: product.id, name: product.name)
        }
    }
}
