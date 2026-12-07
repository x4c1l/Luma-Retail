import Combine
import Foundation
import LumaDomain
import LumaStore
#if os(iOS)
import AVFoundation
#endif

/// Where a scan happens (D12, Technical Requirements §5). The context is
/// explicit so the same camera can add a linked unit, open a product or fill a field.
enum ScanMode: Equatable, CaseIterable {
    /// D14: a match adds one step of the barcode's linked unit to the open cart.
    case sale
    /// D06: a match opens the product.
    case lookup
    /// D07: a match fills the barcode field.
    case capture

    /// The modes that read the catalog. A capture answers before any lookup,
    /// so `performLookup` never queries SQLite for `.capture` (LR-3.2 Bagian C).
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

    /// Short mode pill text matching Stitch `d12_scanner/code.html:116-118`.
    var shortLabel: String {
        switch self {
        case .sale: return "Jual"
        case .lookup: return "Cari"
        case .capture: return "Isi"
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

    /// Viewfinder subtitle matching Stitch `d12_scanner/code.html:128`.
    var reticleHint: String {
        switch self {
        case .sale: return "Jeda aman aktif: scan berulang tidak menggandakan"
        case .lookup: return "Arahkan kamera ke barcode untuk membuka produk"
        case .capture: return "Arahkan kamera ke barcode untuk mengisi kolom kode"
        }
    }

    /// Primary button label on `#scan-manual` (`d12_scanner/code.html:202`).
    var manualSubmitTitle: String {
        switch self {
        case .sale: return "Cari & tambah ke keranjang"
        case .lookup: return "Cari produk"
        case .capture: return "Gunakan kode"
        }
    }

    /// Fallback copy when camera access is denied (`d12_scanner/code.html:213`).
    var deniedDetail: String {
        switch self {
        case .sale: return "Tetap bisa jual lewat barcode manual atau cari produk."
        case .lookup: return "Tetap bisa mencari produk lewat barcode manual di bawah."
        case .capture: return "Tetap bisa mengisi kolom lewat barcode manual di bawah."
        }
    }
}

/// Audible confirmation boundary behind D12 `.sale` additions.
@MainActor
protocol ScanSoundPlaying: AnyObject {
    func playSuccessBeep()
}

/// Offline POS barcode scanner tone player backed by `ScannerBeepWaveform` PCM WAV
/// data in memory. Uses a two-player round-robin pool so rapid consecutive scans
/// (`A` then `B`) never drop or clip the second beep.
@MainActor
final class SystemScanSoundPlayer: ScanSoundPlaying {
    #if os(iOS)
    private let wavData = ScannerBeepWaveform.makeWAVData()
    private var players: [AVAudioPlayer] = []
    private var nextSlot = 0

    init() {
        for _ in 0..<2 {
            if let player = try? AVAudioPlayer(
                data: wavData,
                fileTypeHint: AVFileType.wav.rawValue
            ) {
                player.volume = 0.85
                player.prepareToPlay()
                players.append(player)
            }
        }
    }
    #else
    init() {}
    #endif

    func playSuccessBeep() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        if players.isEmpty {
            if let player = try? AVAudioPlayer(
                data: wavData,
                fileTypeHint: AVFileType.wav.rawValue
            ) {
                player.volume = 0.85
                player.prepareToPlay()
                players.append(player)
            }
        }
        guard !players.isEmpty else { return }
        let player = players[nextSlot % players.count]
        nextSlot = (nextSlot + 1) % players.count
        if player.isPlaying {
            player.stop()
        }
        player.currentTime = 0
        player.play()
        #endif
    }
}

/// D12 scan state and every decision behind it.
///
/// The view only renders this state and forwards camera callbacks; the code,
/// deduplication, busy-gating, and beep-gating decisions sit in `LumaDomain`
/// (`BarcodeText`, `ScanDeduplicator`, `ScanFlowController`, `ScannerBeepWaveform`)
/// and in `LumaStore` (`BarcodeSaleScanResolver`), so they are exercised on Linux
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
    @Published private(set) var lastDetectedCode: String?
    @Published private(set) var isWorking = false
    /// True while an accepted sale write is running. The scan screen keeps
    /// swipe-to-dismiss off during it, so the sheet cannot close before the cart
    /// and its one beep agree.
    @Published private(set) var isCommitting = false
    @Published private(set) var waitMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var successBeepCount = 0
    @Published private(set) var cartLineCount = 0
    @Published private(set) var cartTotal: Money = .zero

    let mode: ScanMode
    /// Token of the scan session this model is showing. Camera callbacks and
    /// lookups carry it, so anything issued before the screen closed is dropped.
    /// A sale read that already reached its commit boundary still finishes its
    /// one cart write, with one beep, when the screen closes during it.
    private(set) var sessionToken: ScanSessionToken
    private let store: any BarcodeStore
    private let cart: CartModel?
    private let flow: ScanFlowController
    private let soundPlayer: any ScanSoundPlaying
    private var cartCancellable: AnyCancellable?

    init(
        store: any BarcodeStore,
        mode: ScanMode,
        cart: CartModel? = nil,
        soundPlayer: (any ScanSoundPlaying)? = nil
    ) {
        let flow = ScanFlowController()
        self.store = store
        self.mode = mode
        self.cart = cart
        self.soundPlayer = soundPlayer ?? SystemScanSoundPlayer()
        self.flow = flow
        self.sessionToken = flow.beginSession()
        if let cart {
            self.cartLineCount = cart.draft.lines.count
            self.cartTotal = cart.draft.total
            self.cartCancellable = cart.$draft.sink { [weak self] draft in
                guard let self else { return }
                if self.cartLineCount != draft.lines.count {
                    self.cartLineCount = draft.lines.count
                }
                if self.cartTotal != draft.total {
                    self.cartTotal = draft.total
                }
            }
        }
        self.flow.onChange = { [weak self] in
            self?.syncFromFlow()
        }
        // The player is captured strongly: an accepted sale write may finish
        // after the screen is gone, and that write still owes its one beep.
        let soundPlayer = self.soundPlayer
        self.flow.onSuccessBeep = {
            soundPlayer.playSuccessBeep()
        }
    }

    var modeTitle: String { mode.title }
    var modeHelper: String { mode.helper }
    var reticleHint: String { mode.reticleHint }
    var manualSubmitTitle: String { mode.manualSubmitTitle }
    var deniedDetail: String { mode.deniedDetail }

    /// Ensures the persisted SQLite cart draft is reflected on the sticky dock
    /// when D12 opens directly from the center Scan button before D14 was opened.
    func loadCartIfNeeded() async {
        guard let cart, cart.lines.isEmpty else { return }
        await cart.load()
    }

    /// One camera callback, bound to the session that started the camera.
    /// Detections from a closed or replaced session are dropped by the flow
    /// before they can touch the cart or the beep.
    func handleDetection(_ codes: [String], session: ScanSessionToken) {
        flow.handleDetection(
            codes,
            session: session,
            requiresCatalogWork: mode.catalogMode != nil
        ) { [weak self] code, fromCamera in
            guard let self else { return .settled(ScanSessionResolution()) }
            return await self.performRead(code, fromCamera: fromCamera)
        }
    }

    /// One frame-presence probe from the camera: the codes that frame could
    /// read, its capture sequence, and whether it held an undecodable barcode.
    /// Only a code's own run of unambiguous absent probes re-arms it.
    func observePresence(_ probe: ScanFrameProbe, session: ScanSessionToken) {
        flow.observePresence(probe, session: session)
    }

    /// Starts a fresh session and invalidates everything issued before it.
    @discardableResult
    func beginSession() -> ScanSessionToken {
        sessionToken = flow.beginSession()
        return sessionToken
    }

    /// The manual field. Preserves input and gives wait feedback if a scan is
    /// still resolving, and bypasses camera dedupe once idle.
    func submitManualCode() async {
        await flow.submitManualCode(
            requiresCatalogWork: mode.catalogMode != nil
        ) { [weak self] code, fromCamera in
            guard let self else { return .settled(ScanSessionResolution()) }
            return await self.performRead(code, fromCamera: fromCamera)
        }
    }

    /// Reverses the last `.added` step when the cashier taps `Batal` on Stitch's
    /// `#scan-match` confirmation strip, without emitting a success beep.
    func undoLastAdded() async {
        guard !isWorking else { return }
        guard case .added(_, _, _, _, _, let record?) = outcome, let cart else {
            flow.clearAfterUndo()
            return
        }
        if let message = await cart.undoScanAddition(record) {
            errorMessage = message
            return
        }
        flow.clearAfterUndo()
    }

    /// Clears the last result so the next scan starts from a clean banner.
    /// Rearms the dedupe too: the owner explicitly asked to scan again.
    func scanAgain() {
        flow.scanAgain()
    }

    /// Called when the view closes: invalidates the session token, then clears
    /// the dedupe, so a camera callback still in flight cannot add a unit to the
    /// next screen. A sale write that already started keeps running; use
    /// `finishAndWait()` when navigation must not happen before it settles.
    func finish() {
        flow.endSession()
    }

    /// Ends the session and waits for an accepted cart write to settle. Explicit
    /// navigation (`Tutup`, `Lihat keranjang`, `Tambah produk`) goes through
    /// this, so the next screen always opens on the cart the scan committed and
    /// its single beep has already played.
    func finishAndWait() async {
        flow.endSession()
        await flow.waitForPendingCommit()
    }

    private func syncFromFlow() {
        if outcome != flow.outcome { outcome = flow.outcome }
        if manualCode != flow.manualCode { manualCode = flow.manualCode }
        if lastDetectedCode != flow.lastDetectedCode { lastDetectedCode = flow.lastDetectedCode }
        if isWorking != flow.isWorking { isWorking = flow.isWorking }
        if isCommitting != flow.isCommitting { isCommitting = flow.isCommitting }
        if waitMessage != flow.waitMessage { waitMessage = flow.waitMessage }
        if errorMessage != flow.errorMessage { errorMessage = flow.errorMessage }
        if successBeepCount != flow.successBeepCount { successBeepCount = flow.successBeepCount }
    }

    /// The catalog read half of one scan. A `.sale` read that finds a sellable
    /// unit returns `.commit`, and the flow writes the cart at its own commit
    /// boundary: the read itself never mutates and never beeps.
    private func performRead(_ code: String, fromCamera: Bool) async -> ScanReadResolution {
        guard let catalogMode = mode.catalogMode else {
            // Capture returns the text to the form; no catalog read or beep.
            return .settled(
                ScanSessionResolution(
                    outcome: .captured(code: code),
                    errorMessage: nil,
                    triggersSuccessBeep: false
                )
            )
        }

        switch catalogMode {
        case .sale:
            guard let cart else {
                return .settled(
                    ScanSessionResolution(
                        outcome: .invalid(message: "Keranjang belum siap."),
                        errorMessage: nil,
                        triggersSuccessBeep: false
                    )
                )
            }
            switch await BarcodeSaleScanResolver.lookupSale(
                code: code,
                barcodeStore: store,
                formatError: StoreErrorMessage.text
            ) {
            case .sellable(let product, let linkedUnit):
                return .commit(
                    ScanCartCommit {
                        switch await cart.addScan(product: product, linkedUnit: linkedUnit) {
                        case .added(let draft):
                            return BarcodeSaleScanResolver.addedResolution(
                                product: product,
                                linkedUnit: linkedUnit,
                                draft: draft
                            )
                        case .failed(let message):
                            return ScanSessionResolution(
                                outcome: .invalid(message: message),
                                errorMessage: message,
                                triggersSuccessBeep: false
                            )
                        }
                    }
                )
            case .archived(let product):
                return .settled(
                    ScanSessionResolution(
                        outcome: .archived(name: product.name),
                        errorMessage: nil,
                        triggersSuccessBeep: false
                    )
                )
            case .unknown:
                return .settled(
                    ScanSessionResolution(
                        outcome: .unknown(code: code),
                        errorMessage: nil,
                        triggersSuccessBeep: false
                    )
                )
            case .failed(let message):
                return .settled(
                    ScanSessionResolution(
                        outcome: fromCamera ? nil : .invalid(message: message),
                        errorMessage: message,
                        triggersSuccessBeep: false
                    )
                )
            }

        case .lookup:
            do {
                let match = try await store.matchScanTarget(code)
                switch match {
                case .active(let product, _):
                    return .settled(
                        ScanSessionResolution(
                            outcome: .matched(productID: product.id, name: product.name),
                            errorMessage: nil,
                            triggersSuccessBeep: false
                        )
                    )
                case .archived(let product):
                    return .settled(
                        ScanSessionResolution(
                            outcome: .archived(name: product.name),
                            errorMessage: nil,
                            triggersSuccessBeep: false
                        )
                    )
                case .unknown:
                    return .settled(
                        ScanSessionResolution(
                            outcome: .unknown(code: code),
                            errorMessage: nil,
                            triggersSuccessBeep: false
                        )
                    )
                }
            } catch {
                let message = StoreErrorMessage.text(
                    for: error,
                    fallback: "Kode gagal diperiksa. Coba lagi."
                )
                return .settled(
                    ScanSessionResolution(
                        outcome: fromCamera ? nil : .invalid(message: message),
                        errorMessage: message,
                        triggersSuccessBeep: false
                    )
                )
            }
        }
    }
}
