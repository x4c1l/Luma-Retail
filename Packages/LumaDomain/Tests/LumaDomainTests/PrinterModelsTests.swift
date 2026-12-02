import XCTest
@testable import LumaDomain

final class PrinterModelsTests: XCTestCase {
    func testConnectionStateTransitionsCoverAllRequiredStates() {
        let profile = PrinterProfile(
            id: UUID(),
            name: "Fixture 58mm",
            transport: .fixture,
            isProtocolVerified: true
        )
        let states: [PrinterConnectionState] = [
            .bluetoothOff,
            .permissionDenied,
            .idle,
            .scanning,
            .noDevicesFound,
            .connecting(printerName: profile.name),
            .ready(profile),
            .disconnected(printerName: profile.name, reason: "Printer dimatikan"),
            .failed(message: "Koneksi gagal")
        ]

        XCTAssertEqual(states.filter { $0.isReady }.count, 1)
        XCTAssertEqual(states.filter { $0.isScanning }.count, 1)
        XCTAssertEqual(PrinterConnectionState.ready(profile).readyProfile, profile)
        XCTAssertNil(PrinterConnectionState.disconnected(printerName: profile.name, reason: nil).readyProfile)
    }

    func testPrintOutcomeDistinguishesConfirmedSentUnconfirmedAndPaperRetry() {
        let confirmed = PrintJobOutcome.confirmed(
            printerName: "Pilot 58mm",
            message: "Cetak berhasil"
        )
        let sentOnly = PrintJobOutcome.sentUnconfirmed(
            printerName: "Pilot 58mm",
            message: "Perintah cetak dikirim"
        )
        let paperFailure = PrintJobOutcome.failed(
            message: "Koneksi terputus saat mencetak",
            shouldCheckPaper: true
        )

        XCTAssertNotEqual(confirmed, sentOnly)
        if case .failed(_, let shouldCheckPaper) = paperFailure {
            XCTAssertTrue(shouldCheckPaper)
        } else {
            XCTFail("expected failed outcome")
        }
    }

    func testBLECommandGuardRejectsWhitespaceNilAndUnverifiedAndNormalizesValidIDs() {
        let id = UUID()

        let whitespaceService = PrinterProfile(
            id: id,
            name: "BT Printer",
            transport: .bleGATT,
            serviceUUID: "   \t\n ",
            writeCharacteristicUUID: "FFE1",
            isProtocolVerified: true
        )
        XCTAssertNil(whitespaceService.serviceUUID)
        XCTAssertEqual(whitespaceService.writeCharacteristicUUID, "FFE1")
        XCTAssertFalse(whitespaceService.canSendPrintCommands)

        let whitespaceWriteChar = PrinterProfile(
            id: id,
            name: "BT Printer",
            transport: .bleGATT,
            serviceUUID: "FFE0",
            writeCharacteristicUUID: "   ",
            notifyCharacteristicUUID: "\n  ",
            isProtocolVerified: true
        )
        XCTAssertEqual(whitespaceWriteChar.serviceUUID, "FFE0")
        XCTAssertNil(whitespaceWriteChar.writeCharacteristicUUID)
        XCTAssertNil(whitespaceWriteChar.notifyCharacteristicUUID)
        XCTAssertFalse(whitespaceWriteChar.canSendPrintCommands)

        let whitespaceBoth = PrinterProfile(
            id: id,
            name: "BT Printer",
            transport: .bleGATT,
            serviceUUID: "  ",
            writeCharacteristicUUID: "\n\t",
            isProtocolVerified: true
        )
        XCTAssertFalse(whitespaceBoth.canSendPrintCommands)

        let nilService = PrinterProfile(
            id: id,
            name: "BT Printer",
            transport: .bleGATT,
            serviceUUID: nil,
            writeCharacteristicUUID: "FFE1",
            isProtocolVerified: true
        )
        XCTAssertFalse(nilService.canSendPrintCommands)

        let nilWriteChar = PrinterProfile(
            id: id,
            name: "BT Printer",
            transport: .bleGATT,
            serviceUUID: "FFE0",
            writeCharacteristicUUID: nil,
            isProtocolVerified: true
        )
        XCTAssertFalse(nilWriteChar.canSendPrintCommands)

        let unverified = PrinterProfile(
            id: id,
            name: "BT Printer",
            transport: .bleGATT,
            serviceUUID: "FFE0",
            writeCharacteristicUUID: "FFE1",
            isProtocolVerified: false
        )
        XCTAssertFalse(unverified.canSendPrintCommands)

        var validBLE = PrinterProfile(
            id: id,
            name: "Pilot 58mm",
            transport: .bleGATT,
            serviceUUID: " FFE0\n",
            writeCharacteristicUUID: "\tFFE1 ",
            notifyCharacteristicUUID: " FFE2 ",
            isProtocolVerified: true
        )
        XCTAssertEqual(validBLE.serviceUUID, "FFE0")
        XCTAssertEqual(validBLE.writeCharacteristicUUID, "FFE1")
        XCTAssertEqual(validBLE.notifyCharacteristicUUID, "FFE2")
        XCTAssertTrue(validBLE.canSendPrintCommands)

        validBLE.serviceUUID = "   "
        XCTAssertFalse(validBLE.canSendPrintCommands)

        let verifiedFixture = PrinterProfile(
            id: id,
            name: "Fixture 58mm",
            transport: .fixture,
            isProtocolVerified: true
        )
        XCTAssertTrue(verifiedFixture.canSendPrintCommands)

        let unverifiedFixture = PrinterProfile(
            id: id,
            name: "Fixture 58mm",
            transport: .fixture,
            isProtocolVerified: false
        )
        XCTAssertFalse(unverifiedFixture.canSendPrintCommands)
    }
}
