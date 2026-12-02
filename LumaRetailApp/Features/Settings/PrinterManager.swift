import Combine
import Foundation
import LumaDomain
import LumaStore

/// Shared printer state and explicit print/retry coordinator (D23, D19, D17, D18).
///
/// Printing is strictly separated from sales and payments: a failed or
/// uncertain print never alters a committed sale, payment, or sales history,
/// and offers an explicit retry action instead.
@MainActor
final class PrinterManager: ObservableObject {
    @Published private(set) var connectionState: PrinterConnectionState
    @Published private(set) var discoveredPrinters: [DiscoveredPrinter]
    @Published private(set) var lastSavedProfile: PrinterProfile?
    @Published private(set) var lastPrintOutcome: PrintJobOutcome?
    @Published private(set) var isPrinting = false
    /// Rendered 58 mm lines from the latest print attempt, kept for inspection
    /// and deterministic fixture tests without touching sale storage.
    @Published private(set) var lastPrintedLines: [String] = []

    private let transport: any PrinterTransport
    private let profileStore: PrinterProfileStore

    init(
        transport: (any PrinterTransport)? = nil,
        profileStore: PrinterProfileStore = PrinterProfileStore()
    ) {
        let resolvedTransport = transport ?? CoreBluetoothPrinterTransport()
        self.transport = resolvedTransport
        self.profileStore = profileStore
        self.connectionState = resolvedTransport.state
        self.discoveredPrinters = resolvedTransport.discoveredPrinters
        self.lastSavedProfile = profileStore.load()

        resolvedTransport.onUpdate = { [weak self] state, printers in
            guard let self else { return }
            self.connectionState = state
            self.discoveredPrinters = printers
            if let readyProfile = state.readyProfile {
                self.lastSavedProfile = readyProfile
                self.profileStore.save(readyProfile)
            }
        }
    }

    var isReady: Bool {
        connectionState.isReady
    }

    /// Honest summary for the D22 Pengaturan > Printer row (SET-01).
    var settingsRowDetail: String {
        switch connectionState {
        case .bluetoothOff:
            return "Bluetooth mati"
        case .permissionDenied:
            return "Izin Bluetooth ditolak"
        case .idle:
            return lastSavedProfile.map { "Terakhir: \($0.name) (belum tersambung)" } ?? "Belum tersambung"
        case .scanning:
            return "Mencari printer…"
        case .noDevicesFound:
            return "Printer tidak ditemukan"
        case .connecting(let name):
            return "Menyambungkan \(name)…"
        case .ready(let profile):
            return "Siap · \(profile.name)"
        case .disconnected(let name, _):
            return "Terputus · \(name)"
        case .failed:
            return "Gagal terhubung"
        }
    }

    func startScan() {
        lastPrintOutcome = nil
        transport.startScan()
    }

    func stopScan() {
        transport.stopScan()
    }

    func connect(_ printer: DiscoveredPrinter) {
        lastPrintOutcome = nil
        transport.connect(printer)
    }

    func disconnect() {
        lastPrintOutcome = nil
        transport.disconnect()
    }

    func clearPrintOutcome() {
        lastPrintOutcome = nil
    }

    func clearSavedPairing() {
        lastPrintOutcome = nil
        lastSavedProfile = nil
        profileStore.clear()
        transport.disconnect()
    }

    /// Prints a committed sale strictly from its stored snapshots (RCP-01, RCP-03).
    func printReceipt(for sale: Sale) async {
        let document = ReceiptPrintConverter.fromSale(sale)
        await sendPrintJob(document)
    }

    /// Prints a synthetic 58 mm sample receipt from D19 or D23 test print.
    func printSample(_ document: PrintableReceipt) async {
        await sendPrintJob(document)
    }

    private func sendPrintJob(_ document: PrintableReceipt) async {
        guard !isPrinting else { return }
        guard let profile = connectionState.readyProfile else {
            lastPrintOutcome = .failed(
                message: "Printer belum siap. Sambungkan printer 58 mm di Pengaturan > Printer.",
                shouldCheckPaper: false
            )
            return
        }
        isPrinting = true
        defer { isPrinting = false }
        lastPrintedLines = Thermal58mmFormatter.renderLines(
            document,
            columns: profile.characterColumns
        )
        lastPrintOutcome = await transport.print(document)
    }
}
