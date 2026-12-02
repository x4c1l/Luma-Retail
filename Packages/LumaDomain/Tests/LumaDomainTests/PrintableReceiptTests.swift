import XCTest
@testable import LumaDomain

final class PrintableReceiptTests: XCTestCase {
    func test58mmFormatterWrapsLongNamesAndKeepsAmountsIntact() {
        let receipt = PrintableReceipt(
            shopName: "Warung Sumber Rejeki Jaya Abadi",
            headerLines: ["Jl. Merdeka Barat No. 123 Kelurahan Sukamaju"],
            reference: "LM-20261202-0007",
            dateText: "2 Des 2026, 14.30",
            lines: [
                PrintableReceipt.Line(
                    productName: "Beras Pandan Wangi Cap Bunga Melati Kemasan 5 kg",
                    quantityAndUnitText: "1 sak × Rp72.000",
                    lineTotalText: "Rp72.000"
                ),
                PrintableReceipt.Line(
                    productName: "Teh Celup",
                    quantityAndUnitText: "2 kotak × Rp5.000",
                    lineTotalText: "Rp10.000"
                )
            ],
            subtotalText: "Rp82.000",
            discountLabel: "Diskon 10%",
            discountAmountText: "-Rp8.200",
            taxLabel: "PPN (11%)",
            taxAmountText: "Rp8.118",
            totalText: "Rp81.918",
            paymentMethodText: "Tunai",
            footerLines: ["Terima kasih sudah berbelanja di toko kami setiap hari"]
        )

        let lines = Thermal58mmFormatter.renderLines(receipt, columns: 32)
        XCTAssertTrue(lines.allSatisfy { $0.count <= 32 }, "every 58 mm line fits within 32 columns: \(lines)")
        XCTAssertTrue(lines.contains { $0.trimmingCharacters(in: .whitespaces) == "Rp72.000" })
        XCTAssertTrue(lines.contains { $0.contains("Teh Celup") && $0.hasSuffix("Rp10.000") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("Subtotal") && $0.hasSuffix("Rp82.000") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("Diskon 10%") && $0.hasSuffix("-Rp8.200") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("PPN (11%)") && $0.hasSuffix("Rp8.118") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("Total") && $0.hasSuffix("Rp81.918") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("Bayar") && $0.hasSuffix("Tunai") })
        XCTAssertTrue(lines.contains { $0.contains("Jl. Merdeka Barat") })
        XCTAssertTrue(lines.contains { $0.contains("Terima kasih sudah berbelanja") })
    }

    func test58mmFormatterIncludesVoidMarkerAndReason() {
        let receipt = PrintableReceipt(
            shopName: "Warung Sari",
            reference: "LM-20261202-0008",
            dateText: "2 Des 2026, 15.00",
            isVoided: true,
            voidedAtText: "2 Des 2026, 15.10",
            voidReason: "Salah input jumlah barang",
            lines: [
                PrintableReceipt.Line(
                    productName: "Gula Pasir 1 kg",
                    quantityAndUnitText: "1 kg × Rp17.000",
                    lineTotalText: "Rp17.000"
                )
            ],
            subtotalText: "Rp17.000",
            totalText: "Rp17.000",
            paymentMethodText: "QRIS"
        )

        let lines = Thermal58mmFormatter.renderLines(receipt, columns: 32)
        XCTAssertTrue(lines.allSatisfy { $0.count <= 32 })
        XCTAssertTrue(lines.contains { $0.contains("*** BATAL ***") })
        XCTAssertTrue(lines.contains { $0.contains("Batal: 2 Des 2026, 15.10") })
        XCTAssertTrue(lines.contains { $0.contains("Alasan: Salah input jumlah") })
    }

    func testSplitLinesTrimsAndDropsBlankLines() {
        let split = PrintableReceipt.splitLines("  Baris 1  \n\n  Baris 2 \r\n  ")
        XCTAssertEqual(split, ["Baris 1", "Baris 2"])
        XCTAssertEqual(PrintableReceipt.splitLines(nil), [])
    }

    func testUnverifiedBLEProfileCannotSendCommands() {
        let id = UUID()
        let unverified = PrinterProfile(
            id: id,
            name: "Unknown BT Printer",
            transport: .bleGATT,
            serviceUUID: "FFE0",
            writeCharacteristicUUID: "FFE1",
            isProtocolVerified: false
        )
        XCTAssertFalse(unverified.canSendPrintCommands)

        let missingChar = PrinterProfile(
            id: id,
            name: "No Char Printer",
            transport: .bleGATT,
            serviceUUID: "FFE0",
            writeCharacteristicUUID: nil,
            isProtocolVerified: true
        )
        XCTAssertFalse(missingChar.canSendPrintCommands)

        let verifiedBLE = PrinterProfile(
            id: id,
            name: "Pilot 58mm",
            transport: .bleGATT,
            serviceUUID: "FFE0",
            writeCharacteristicUUID: "FFE1",
            isProtocolVerified: true
        )
        XCTAssertTrue(verifiedBLE.canSendPrintCommands)

        let fixture = PrinterProfile(
            id: id,
            name: "Fixture 58mm",
            transport: .fixture,
            isProtocolVerified: true
        )
        XCTAssertTrue(fixture.canSendPrintCommands)
    }
}
