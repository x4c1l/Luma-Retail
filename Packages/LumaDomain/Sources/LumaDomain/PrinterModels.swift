import Foundation

/// Transport mechanism used to communicate with a 58 mm thermal printer.
public enum PrinterTransportKind: String, Codable, Equatable, Sendable {
    /// Core Bluetooth Low Energy GATT transport.
    case bleGATT
    /// Deterministic test/fixture transport for Linux and unit tests.
    case fixture
}

/// Per-model 58 mm printer capability profile (Technical Requirements §5).
///
/// No physical printer model has been verified yet, so `isProtocolVerified`
/// defaults to `false` until an exact model and GATT/ESC-POS protocol is
/// tested on iPhone.
public struct PrinterProfile: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var modelName: String?
    public var transport: PrinterTransportKind
    public var paperWidthMillimeters: Int
    public var usablePixelWidth: Int
    public var characterColumns: Int
    public var supportsRaster: Bool
    public var serviceUUID: String?
    public var writeCharacteristicUUID: String?
    public var notifyCharacteristicUUID: String?
    public var chunkSizeBytes: Int
    public var usesFlowControl: Bool
    public var isProtocolVerified: Bool

    public init(
        id: UUID,
        name: String,
        modelName: String? = nil,
        transport: PrinterTransportKind = .bleGATT,
        paperWidthMillimeters: Int = 58,
        usablePixelWidth: Int = 384,
        characterColumns: Int = Thermal58mmFormatter.defaultColumns,
        supportsRaster: Bool = false,
        serviceUUID: String? = nil,
        writeCharacteristicUUID: String? = nil,
        notifyCharacteristicUUID: String? = nil,
        chunkSizeBytes: Int = 180,
        usesFlowControl: Bool = true,
        isProtocolVerified: Bool = false
    ) {
        self.id = id
        self.name = name
        self.modelName = modelName
        self.transport = transport
        self.paperWidthMillimeters = paperWidthMillimeters
        self.usablePixelWidth = usablePixelWidth
        self.characterColumns = characterColumns
        self.supportsRaster = supportsRaster
        self.serviceUUID = Self.normalizedIdentifier(serviceUUID)
        self.writeCharacteristicUUID = Self.normalizedIdentifier(writeCharacteristicUUID)
        self.notifyCharacteristicUUID = Self.normalizedIdentifier(notifyCharacteristicUUID)
        self.chunkSizeBytes = max(20, chunkSizeBytes)
        self.usesFlowControl = usesFlowControl
        self.isProtocolVerified = isProtocolVerified
    }

    /// True only when the profile identifies an explicit write characteristic
    /// and a verified printer protocol. Unverified devices must never receive
    /// blind print commands.
    public var canSendPrintCommands: Bool {
        guard isProtocolVerified else { return false }
        if transport == .fixture { return true }
        guard
            Self.normalizedIdentifier(serviceUUID) != nil,
            Self.normalizedIdentifier(writeCharacteristicUUID) != nil
        else {
            return false
        }
        return true
    }

    private static func normalizedIdentifier(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// A peripheral found during Bluetooth discovery or fixture scanning.
public struct DiscoveredPrinter: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let rssi: Int?
    public let profile: PrinterProfile

    public init(id: UUID, name: String, rssi: Int? = nil, profile: PrinterProfile) {
        self.id = id
        self.name = name
        self.rssi = rssi
        self.profile = profile
    }
}

/// Honest connection state for D23 Printer and receipt print controls.
public enum PrinterConnectionState: Equatable, Sendable {
    case bluetoothOff
    case permissionDenied
    case idle
    case scanning
    case noDevicesFound
    case connecting(printerName: String)
    case ready(PrinterProfile)
    case disconnected(printerName: String, reason: String?)
    case failed(message: String)

    public var readyProfile: PrinterProfile? {
        if case .ready(let profile) = self { return profile }
        return nil
    }

    public var isScanning: Bool {
        if case .scanning = self { return true }
        return false
    }

    public var isReady: Bool {
        readyProfile != nil
    }
}

/// Result of a print or test-print attempt (Design Brief §4 & Technical Requirements §4).
///
/// Only `.confirmed` may report **Cetak berhasil**. Transport-only delivery
/// reports **Perintah cetak dikirim** (`.sentUnconfirmed`). Failures keep the
/// sale intact and offer manual retry.
public enum PrintJobOutcome: Equatable, Sendable {
    case confirmed(printerName: String, message: String)
    case sentUnconfirmed(printerName: String, message: String)
    case failed(message: String, shouldCheckPaper: Bool)
}
