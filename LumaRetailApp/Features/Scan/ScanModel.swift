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
/// The view only renders this state and forwards camera callbacks; the code and
/// busy-gating decisions sit in `LumaDomain` (`BarcodeText`, `ScanDeduplicator`,
/// `ScanFlowController`) and in `BarcodeStore`, so they are exercised on Linux
/// without a camera.
@MainActor
final class ScanModel: ObservableObject {
    typealias Outcome = ScanSessionOutcome

    @Published private(set) var outcome: Outcome = .idle
    @Published var manualCode = "" {
        didSet {
            if flow.manualCode != manualCode {
                flow.manualCode = manualCode
            }
        }
    }
    @Published private(set) var isWorking = false
    @Published private(set) var waitMessage: String?
    @Published private(set) var errorMessage: String?

    private let store: any BarcodeStore
    private let cart: CartModel?
    private let mode: ScanMode
    private let flow: ScanFlowController

    init(
        store: any BarcodeStore,
        mode: ScanMode,
        cart: CartModel? = nil,
        cooldown: TimeInterval = 2,
        clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.store = store
        self.mode = mode
        self.cart = cart
        self.flow = ScanFlowController(cooldown: cooldown, clock: clock)
        self.flow.onChange = { [weak self] in
            self?.syncFromFlow()
        }
    }

    var modeTitle: String { mode.title }
    var modeHelper: String { mode.helper }

    /// One camera callback. Repeated detections of a code already acted on are
    /// dropped until it leaves the frame for the cooldown.
    func handleDetection(_ codes: [String]) {
        flow.handleDetection(
            codes,
            requiresCatalogWork: mode.catalogMode != nil
        ) { [weak self] code, fromCamera in
            guard let self else { return ScanSessionResolution() }
            return await self.performLookup(code, fromCamera: fromCamera)
        }
    }

    /// The manual field. Preserves input and gives wait feedback if a scan is
    /// still resolving, and bypasses camera dedupe once idle.
    func submitManualCode() async {
        await flow.submitManualCode(
            requiresCatalogWork: mode.catalogMode != nil
        ) { [weak self] code, fromCamera in
            guard let self else { return ScanSessionResolution() }
            return await self.performLookup(code, fromCamera: fromCamera)
        }
    }

    /// Clears the last result so the next scan starts from a clean banner.
    /// Rearms the dedupe too: the owner explicitly asked to scan again.
    func scanAgain() {
        flow.scanAgain()
    }

    /// Called when the view closes: the next session starts fresh.
    func finish() {
        flow.finish()
    }

    private func syncFromFlow() {
        if outcome != flow.outcome { outcome = flow.outcome }
        if manualCode != flow.manualCode { manualCode = flow.manualCode }
        if isWorking != flow.isWorking { isWorking = flow.isWorking }
        if waitMessage != flow.waitMessage { waitMessage = flow.waitMessage }
        if errorMessage != flow.errorMessage { errorMessage = flow.errorMessage }
    }

    private func performLookup(_ code: String, fromCamera: Bool) async -> ScanSessionResolution {
        guard let catalogMode = mode.catalogMode else {
            // Capture returns the text to the form; no catalog read is needed.
            return ScanSessionResolution(outcome: .captured(code: code), errorMessage: nil)
        }

        do {
            let match = try await store.matchBarcode(code)
            switch match {
            case .active(let product):
                return await apply(match: product, mode: catalogMode)
            case .archived(let product):
                return ScanSessionResolution(
                    outcome: .archived(name: product.name),
                    errorMessage: nil
                )
            case .unknown:
                return ScanSessionResolution(
                    outcome: .unknown(code: code),
                    errorMessage: nil
                )
            }
        } catch {
            let message = StoreErrorMessage.text(
                for: error,
                fallback: "Kode gagal diperiksa. Coba lagi."
            )
            return ScanSessionResolution(
                outcome: fromCamera ? nil : .invalid(message: message),
                errorMessage: message
            )
        }
    }

    private func apply(
        match product: ProductSummary,
        mode: ScanMode.CatalogMode
    ) async -> ScanSessionResolution {
        switch mode {
        case .sale:
            guard let cart else {
                return ScanSessionResolution(
                    outcome: .invalid(message: "Keranjang belum siap."),
                    errorMessage: nil
                )
            }
            if let message = await cart.addScan(product) {
                return ScanSessionResolution(
                    outcome: .invalid(message: message),
                    errorMessage: message
                )
            }
            let cartQuantityText = cart.draft.lines
                .first { $0.productID == product.id && $0.factor.thousandths == 1_000 }?
                .quantity.displayText ?? product.baseIncrement.displayText
            return ScanSessionResolution(
                outcome: .added(
                    name: product.name,
                    quantityText: product.baseIncrement.displayText,
                    unitLabel: product.baseUnitLabel,
                    cartQuantityText: cartQuantityText,
                    cartLineCount: cart.draft.lines.count
                ),
                errorMessage: nil
            )
        case .lookup:
            return ScanSessionResolution(
                outcome: .matched(productID: product.id, name: product.name),
                errorMessage: nil
            )
        }
    }
}
