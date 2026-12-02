import Foundation
import LumaDomain
#if canImport(CoreBluetooth)
import CoreBluetooth
#endif

/// Transport surface for 58 mm Bluetooth thermal printers.
///
/// The UI and `PrinterManager` talk only to this protocol so CoreBluetooth
/// can be replaced by a deterministic fixture transport in tests without
/// claiming physical printer support before a pilot model is verified.
@MainActor
protocol PrinterTransport: AnyObject {
    var state: PrinterConnectionState { get }
    var discoveredPrinters: [DiscoveredPrinter] { get }
    var onUpdate: ((PrinterConnectionState, [DiscoveredPrinter]) -> Void)? { get set }

    func startScan()
    func stopScan()
    func connect(_ printer: DiscoveredPrinter)
    func disconnect()
    func print(_ receipt: PrintableReceipt) async -> PrintJobOutcome
}

/// Persists the last selected printer profile locally in `UserDefaults`.
///
/// Reopening the app never assumes the printer is still connected; the stored
/// profile is informational until revalidated or reconnected.
final class PrinterProfileStore {
    private let defaults: UserDefaults
    private let key = "luma.retail.printer.last_profile"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> PrinterProfile? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PrinterProfile.self, from: data)
    }

    func save(_ profile: PrinterProfile) {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        defaults.set(data, forKey: key)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}

#if canImport(CoreBluetooth)
/// CoreBluetooth GATT transport.
///
/// Initializes `CBCentralManager` lazily on `startScan()` so Bluetooth
/// permission is requested only when the owner opens discovery. Because no
/// physical pilot model/protocol UUIDs have been verified yet, `print(_:)`
/// refuses to send blind bytes to unverified peripherals.
@MainActor
final class CoreBluetoothPrinterTransport: NSObject, PrinterTransport, CBCentralManagerDelegate, CBPeripheralDelegate {
    private(set) var state: PrinterConnectionState = .idle
    private(set) var discoveredPrinters: [DiscoveredPrinter] = []
    var onUpdate: ((PrinterConnectionState, [DiscoveredPrinter]) -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var pendingConnectID: UUID?
    private var scanPendingPowerOn = false

    func startScan() {
        if central == nil {
            scanPendingPowerOn = true
            state = .scanning
            emit()
            central = CBCentralManager(delegate: self, queue: .main)
            return
        }
        guard let central else { return }
        applyAuthorizationOrState(central)
        guard central.state == .poweredOn else {
            if central.state == .unknown || central.state == .resetting {
                scanPendingPowerOn = true
            }
            return
        }
        beginScanning(central)
    }

    func stopScan() {
        scanPendingPowerOn = false
        central?.stopScan()
        if case .scanning = state {
            state = discoveredPrinters.isEmpty ? .noDevicesFound : .idle
            emit()
        }
    }

    func connect(_ printer: DiscoveredPrinter) {
        guard let central, central.state == .poweredOn else {
            state = .failed(message: "Bluetooth belum siap untuk menyambungkan printer.")
            emit()
            return
        }
        guard let peripheral = peripherals[printer.id] else {
            state = .failed(message: "Perangkat \(printer.name) tidak lagi ditemukan. Cari ulang.")
            emit()
            return
        }
        central.stopScan()
        pendingConnectID = printer.id
        state = .connecting(printerName: printer.name)
        emit()
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    func disconnect() {
        pendingConnectID = nil
        if let connectedPeripheral {
            let name = connectedPeripheral.name ?? "Printer"
            central?.cancelPeripheralConnection(connectedPeripheral)
            self.connectedPeripheral = nil
            state = .disconnected(printerName: name, reason: nil)
            emit()
        } else {
            state = .idle
            emit()
        }
    }

    func print(_ receipt: PrintableReceipt) async -> PrintJobOutcome {
        guard let profile = state.readyProfile else {
            return .failed(
                message: "Printer belum siap. Sambungkan printer terlebih dahulu.",
                shouldCheckPaper: false
            )
        }
        guard profile.canSendPrintCommands else {
            return .failed(
                message: "Model atau protokol printer \(profile.name) belum terverifikasi. Perintah cetak tidak dikirim.",
                shouldCheckPaper: false
            )
        }
        // Physical GATT write requires a verified service/characteristic pair
        // tested on the pilot printer model.
        return .failed(
            message: "Pengiriman GATT memerlukan uji perangkat fisik pada model teridentifikasi.",
            shouldCheckPaper: false
        )
    }

    // MARK: - CBCentralManagerDelegate

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            self.handleCentralState(central)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "Perangkat Bluetooth"
        let rssiValue = RSSI.intValue
        Task { @MainActor in
            self.peripherals[peripheral.identifier] = peripheral
            let profile = PrinterProfile(
                id: peripheral.identifier,
                name: name,
                transport: .bleGATT,
                isProtocolVerified: false
            )
            let item = DiscoveredPrinter(
                id: peripheral.identifier,
                name: name,
                rssi: rssiValue,
                profile: profile
            )
            if let index = self.discoveredPrinters.firstIndex(where: { $0.id == item.id }) {
                self.discoveredPrinters[index] = item
            } else {
                self.discoveredPrinters.append(item)
            }
            self.emit()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.connectedPeripheral = peripheral
            self.pendingConnectID = nil
            let name = peripheral.name ?? "Printer"
            let profile = self.discoveredPrinters.first(where: { $0.id == peripheral.identifier })?.profile
                ?? PrinterProfile(id: peripheral.identifier, name: name, isProtocolVerified: false)
            self.state = .ready(profile)
            self.emit()
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        Task { @MainActor in
            self.pendingConnectID = nil
            self.state = .failed(
                message: error?.localizedDescription ?? "Gagal menyambungkan ke \(peripheral.name ?? "printer")."
            )
            self.emit()
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        Task { @MainActor in
            if self.connectedPeripheral?.identifier == peripheral.identifier {
                self.connectedPeripheral = nil
            }
            let name = peripheral.name ?? "Printer"
            self.state = .disconnected(
                printerName: name,
                reason: error?.localizedDescription
            )
            self.emit()
        }
    }

    // MARK: - Helpers

    private func handleCentralState(_ central: CBCentralManager) {
        applyAuthorizationOrState(central)
        if central.state == .poweredOn && scanPendingPowerOn {
            scanPendingPowerOn = false
            beginScanning(central)
        }
    }

    private func applyAuthorizationOrState(_ central: CBCentralManager) {
        if CBCentralManager.authorization == .denied || CBCentralManager.authorization == .restricted {
            scanPendingPowerOn = false
            state = .permissionDenied
            emit()
            return
        }
        switch central.state {
        case .poweredOff:
            scanPendingPowerOn = false
            connectedPeripheral = nil
            state = .bluetoothOff
            emit()
        case .unauthorized:
            scanPendingPowerOn = false
            state = .permissionDenied
            emit()
        case .unsupported:
            scanPendingPowerOn = false
            state = .failed(message: "Perangkat ini tidak mendukung Bluetooth LE.")
            emit()
        case .poweredOn, .resetting, .unknown:
            break
        @unknown default:
            break
        }
    }

    private func beginScanning(_ central: CBCentralManager) {
        discoveredPrinters = []
        state = .scanning
        emit()
        central.scanForPeripherals(withServices: nil, options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])
    }

    private func emit() {
        onUpdate?(state, discoveredPrinters)
    }
}
#else
/// Fallback transport for non-Apple environments (e.g. Linux `swiftc -parse`).
@MainActor
final class CoreBluetoothPrinterTransport: PrinterTransport {
    private(set) var state: PrinterConnectionState = .failed(
        message: "Bluetooth hanya tersedia di iPhone."
    )
    private(set) var discoveredPrinters: [DiscoveredPrinter] = []
    var onUpdate: ((PrinterConnectionState, [DiscoveredPrinter]) -> Void)?

    func startScan() { onUpdate?(state, discoveredPrinters) }
    func stopScan() {}
    func connect(_ printer: DiscoveredPrinter) {}
    func disconnect() {}
    func print(_ receipt: PrintableReceipt) async -> PrintJobOutcome {
        .failed(message: "Bluetooth hanya tersedia di iPhone.", shouldCheckPaper: false)
    }
}
#endif
