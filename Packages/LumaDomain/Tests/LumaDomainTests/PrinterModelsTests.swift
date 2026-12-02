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
}
