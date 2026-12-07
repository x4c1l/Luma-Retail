import XCTest
import LumaDomain
@testable import LumaStore

/// SCN-01 and CAT-02 at the store boundary: an exact text lookup, leading zeros
/// preserved, archived products identified, and no writes on the read path.
final class BarcodeLookupTests: XCTestCase {
    private func makeStore() async throws -> (TestDatabase, LumaStore) {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        return (database, store)
    }

    private func makeProduct(
        store: LumaStore,
        name: String = "Kopi Bubuk",
        barcode: String?,
        price: Int64 = 25_000
    ) async throws -> Product {
        try await store.createProduct(
            ProductDraft(
                name: name,
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: price,
                barcode: barcode,
                openingQuantity: Quantity(thousandths: 5_000)
            )
        )
    }

    func testActiveProductIsMatchedWithLeadingZerosIntact() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await makeProduct(store: store, barcode: "0123456789012")

        let match = try await store.matchBarcode("0123456789012")
        guard case .active(let summary) = match else {
            return XCTFail("expected an active match, got \(match)")
        }
        XCTAssertEqual(summary.id, product.id)
        XCTAssertEqual(summary.name, "Kopi Bubuk")
        XCTAssertEqual(summary.sellingPrice, Money(rupiah: 25_000))
        XCTAssertEqual(summary.baseIncrement, .one)
        XCTAssertEqual(summary.baseUnitLabel, "bungkus")
        XCTAssertEqual(summary.barcode, "0123456789012")
        await store.close()
        _ = database
    }

    func testTheLookupIsExactAndDoesNotParseTheCodeAsANumber() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        _ = try await makeProduct(store: store, barcode: "012345")

        // Dropping the leading zero must not find the product.
        guard case .unknown = try await store.matchBarcode("12345") else {
            return XCTFail("a code without its leading zero must not match")
        }
        guard case .unknown = try await store.matchBarcode("0123456") else {
            return XCTFail("a longer code must not match by prefix")
        }
        // Outer whitespace is trimmed, exactly like a manual entry.
        guard case .active = try await store.matchBarcode(" 012345\n") else {
            return XCTFail("outer whitespace must be trimmed")
        }
        await store.close()
        _ = database
    }

    func testUnknownCodeMatchesNothingAndWritesNothing() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        _ = try await makeProduct(store: store, barcode: "0896123")

        guard case .unknown = try await store.matchBarcode("9999999") else {
            return XCTFail("expected unknown")
        }

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM barcode"), 1)
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_line"), 0)
        await store.close()
    }

    func testArchivedProductIsIdentifiedAndIsNotSold() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await makeProduct(store: store, barcode: "04210005")
        try await store.archiveProduct(id: product.id)

        let match = try await store.matchBarcode("04210005")
        guard case .archived(let summary) = match else {
            return XCTFail("expected an archived match, got \(match)")
        }
        XCTAssertEqual(summary.id, product.id)
        XCTAssertFalse(summary.isActive)

        // The scan path must not add an archived product to the cart.
        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)
        await store.close()
        _ = database
    }

    func testTextCodesMatchExactly() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        _ = try await makeProduct(store: store, name: "Sabun", barcode: "ABC-128")

        guard case .active(let summary) = try await store.matchBarcode("ABC-128") else {
            return XCTFail("expected the Code 128 fixture to match")
        }
        XCTAssertEqual(summary.name, "Sabun")
        guard case .unknown = try await store.matchBarcode("abc-128") else {
            return XCTFail("codes are case sensitive text")
        }
        await store.close()
        _ = database
    }

    /// SCN-01 sale context: a matched scan adds exactly one base increment to
    /// the open cart, on one line, and a second scan grows that same line.
    func testAMatchedSaleAddsOneIncrementToTheOpenCart() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let product = try await store.createProduct(
            ProductDraft(
                name: "Gula Pasir",
                baseUnitLabel: "bungkus",
                baseIncrement: Quantity(thousandths: 500),
                sellingPriceRupiah: 12_000,
                barcode: "0896123",
                openingQuantity: Quantity(thousandths: 5_000)
            )
        )

        guard case .active(let summary) = try await store.matchBarcode("0896123") else {
            return XCTFail("expected an active match")
        }
        XCTAssertEqual(summary.baseIncrement, Quantity(thousandths: 500))

        var cart = try await store.addToCart(
            productID: summary.id,
            quantityThousandths: summary.baseIncrement.thousandths
        )
        XCTAssertEqual(cart.lines.count, 1)
        XCTAssertEqual(cart.lines.first?.productID, product.id)
        XCTAssertEqual(cart.lines.first?.quantity, Quantity(thousandths: 500))
        XCTAssertEqual(cart.totalQuantityThousandths, 500)
        XCTAssertEqual(cart.lines.first?.lineGross, Money(rupiah: 6_000))
        XCTAssertEqual(cart.total, Money(rupiah: 6_000))

        // A second scan of the same code grows the same line by one increment.
        cart = try await store.addToCart(
            productID: summary.id,
            quantityThousandths: summary.baseIncrement.thousandths
        )
        XCTAssertEqual(cart.lines.count, 1, "a repeat scan must not create a second line")
        XCTAssertEqual(cart.totalQuantityThousandths, 1_000)
        XCTAssertEqual(cart.total, Money(rupiah: 12_000))
        await store.close()
        _ = database
    }

    /// The match itself never writes: the cart only changes when the sale path
    /// adds the product.
    func testAMatchLeavesTheCartUntouched() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        _ = try await makeProduct(store: store, barcode: "04210005")

        _ = try await store.matchBarcode("04210005")
        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)

        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_line"), 0)
        await store.close()
    }

    func testBlankCodeIsRejected() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        do {
            _ = try await store.matchBarcode("   ")
            XCTFail("a blank code must be rejected")
        } catch let error as StoreError {
            XCTAssertEqual(error, .invalidValue("Kode barcode kosong."))
        }
        await store.close()
        _ = database
    }

    @MainActor
    func testBatch3D12SaleSequenceAHoldBReAimAForeignArchivedAndLinkedUnitWithRealSQLite() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let codeA = "0089988662014"
        let codeB = "8998866200021"
        let codeBDus = "18998866200028"
        let codeBPaletNoPrice = "28998866200025"
        let codeArchived = "8990007777777"
        let codeForeign = "8990001122334"

        let productA = try await store.createProduct(
            ProductDraft(
                name: "Mi Goreng",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 3_500,
                barcode: codeA,
                openingQuantity: Quantity(thousandths: 40_000)
            )
        )
        let productB = try await store.createProduct(
            ProductDraft(
                name: "Teh Botol",
                baseUnitLabel: "botol",
                sellingPriceRupiah: 5_000,
                barcode: codeB,
                openingQuantity: Quantity(thousandths: 48_000)
            )
        )
        let dusB = try await store.createUnit(
            UnitDraft(
                productID: productB.id,
                label: "Dus",
                factor: Quantity(thousandths: 24_000),
                sellingPriceRupiah: 110_000,
                barcode: codeBDus
            )
        )
        _ = try await store.createUnit(
            UnitDraft(
                productID: productB.id,
                label: "Palet",
                factor: Quantity(thousandths: 240_000),
                sellingPriceRupiah: nil,
                barcode: codeBPaletNoPrice
            )
        )
        let archivedProduct = try await store.createProduct(
            ProductDraft(
                name: "Kopi Lama",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 2_500,
                barcode: codeArchived
            )
        )
        try await store.archiveProduct(id: archivedProduct.id)

        let controller = ScanFlowController()
        guard let session = controller.session else { return XCTFail("no session") }
        var beeps = 0
        controller.onSuccessBeep = { beeps += 1 }

        // The same two-phase shape ScanModel uses: a read that never writes,
        // then a commit the flow runs exactly once while the session is live.
        var probeSequence: UInt64 = 0
        func probe(_ codes: [String]) -> ScanFrameProbe {
            probeSequence += 1
            return ScanFrameProbe(sequence: probeSequence, codes: codes)
        }

        let runCameraFrame: @MainActor ([String]) async -> Void = { codes in
            controller.handleDetection(codes, session: session, requiresCatalogWork: true) { detected, fromCamera in
                switch await BarcodeSaleScanResolver.lookupSale(
                    code: detected,
                    barcodeStore: store
                ) {
                case .sellable(let product, let linkedUnit):
                    return .commit(
                        ScanCartCommit {
                            do {
                                let draft = try await store.addToCart(
                                    productID: product.id,
                                    unitID: linkedUnit.id,
                                    quantityThousandths: linkedUnit.saleStep.thousandths
                                )
                                return BarcodeSaleScanResolver.addedResolution(
                                    product: product,
                                    linkedUnit: linkedUnit,
                                    draft: draft
                                )
                            } catch {
                                let message = BarcodeSaleScanResolver.defaultErrorText(
                                    for: error,
                                    fallback: "Produk gagal ditambahkan ke keranjang."
                                )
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
                        ScanSessionResolution(outcome: .archived(name: product.name))
                    )
                case .unknown:
                    return .settled(
                        ScanSessionResolution(outcome: .unknown(code: detected))
                    )
                case .failed(let message):
                    return .settled(
                        ScanSessionResolution(
                            outcome: fromCamera ? nil : .invalid(message: message),
                            errorMessage: message
                        )
                    )
                }
            }
            await Task.yield()
            while controller.isWorking {
                await Task.yield()
            }
        }

        // 1. Scan A (leading zero intact) -> +1 bungkus, 1 beep, banner built
        //    from the committed draft.
        await runCameraFrame([codeA])
        var cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 1)
        XCTAssertEqual(cart.lines.first?.productID, productA.id)
        XCTAssertEqual(cart.lines.first?.quantity, .one)
        XCTAssertEqual(cart.total, Money(rupiah: 3_500))
        XCTAssertEqual(beeps, 1)
        guard case .added(let addedName, let addedQty, let addedUnit, let cartQty, let lineCount, let record) = controller.outcome else {
            return XCTFail("expected an added banner, got \(controller.outcome)")
        }
        XCTAssertEqual(addedName, "Mi Goreng")
        XCTAssertEqual(addedQty, "1")
        XCTAssertEqual(addedUnit, "bungkus")
        XCTAssertEqual(cartQty, "1")
        XCTAssertEqual(lineCount, 1)
        XCTAssertEqual(record?.addedThousandths, 1_000)
        XCTAssertEqual(record?.unitPrice, Money(rupiah: 3_500))

        // 2. Hold A continuously in view, including a silent decode gap -> no
        //    extra unit, no extra beep. Time alone never re-arms a held code.
        for _ in 0..<4 {
            await runCameraFrame([codeA])
        }
        cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 1)
        XCTAssertEqual(cart.lines.first?.quantity, .one)
        XCTAssertEqual(beeps, 1)

        // 3. Aim at B immediately -> +1 botol, 2nd beep.
        await runCameraFrame([codeB])
        cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 2)
        XCTAssertEqual(cart.total, Money(rupiah: 8_500))
        XCTAssertEqual(beeps, 2)

        // 4. Deliberately re-aim A after the presence probe saw a full run of
        //    empty frames -> A x2, B x1, 3rd beep. A decode in between restarts
        //    the run, so the probes come after the last decode of A.
        controller.observePresence(probe([]), session: session)
        controller.observePresence(probe([]), session: session)
        controller.observePresence(probe([]), session: session)
        await runCameraFrame([codeA])
        cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 2)
        let lineA = try XCTUnwrap(cart.lines.first { $0.productID == productA.id })
        let lineBBase = try XCTUnwrap(cart.lines.first { $0.productID == productB.id && $0.productUnitID == productB.baseUnitID })
        XCTAssertEqual(lineA.quantity, Quantity(thousandths: 2_000))
        XCTAssertEqual(lineBBase.quantity, .one)
        XCTAssertEqual(cart.total, Money(rupiah: 12_000))
        XCTAssertEqual(beeps, 3)

        // 5. Foreign unknown barcode -> .unknown outcome, cart stays A x2 & B x1, zero beep.
        await runCameraFrame([codeForeign])
        XCTAssertEqual(controller.outcome, .unknown(code: codeForeign))
        cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 2)
        XCTAssertEqual(cart.total, Money(rupiah: 12_000))
        XCTAssertEqual(beeps, 3)

        // 6. Archived product barcode -> .archived outcome, cart unchanged, zero beep.
        await runCameraFrame([codeArchived])
        XCTAssertEqual(controller.outcome, .archived(name: "Kopi Lama"))
        XCTAssertEqual(beeps, 3)

        // 7. Non-sellable unit barcode (no selling price) -> .invalid outcome, cart unchanged, zero beep.
        await runCameraFrame([codeBPaletNoPrice])
        guard case .invalid(let paletMessage) = controller.outcome else {
            return XCTFail("expected invalid outcome for unsellable unit, got \(controller.outcome)")
        }
        XCTAssertTrue(paletMessage.contains("Palet"), paletMessage)
        cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 2)
        XCTAssertEqual(cart.total, Money(rupiah: 12_000))
        XCTAssertEqual(beeps, 3)

        // 8. Linked alternative-unit barcode (`Dus`) -> adds 1 Dus (not 1 botol!), 4th beep.
        await runCameraFrame([codeBDus])
        cart = try await store.currentCart()
        XCTAssertEqual(cart.lines.count, 3)
        let lineBDus = try XCTUnwrap(cart.lines.first { $0.productUnitID == dusB.id })
        XCTAssertEqual(lineBDus.unitLabel, "Dus")
        XCTAssertEqual(lineBDus.quantity, .one)
        XCTAssertEqual(lineBDus.baseQuantity, Quantity(thousandths: 24_000))
        XCTAssertEqual(lineBDus.unitPrice, Money(rupiah: 110_000))
        XCTAssertEqual(cart.total, Money(rupiah: 122_000))
        XCTAssertEqual(beeps, 4)

        await store.close()
        _ = database
    }

    func testArchivedAlternativeUnitBarcodeCannotSellBaseUnitAndLosesToActiveReusedOwner() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        // Alphabetically "Air Mineral" < "Sabun Mandi", testing that bc.is_active DESC wins over p.name.
        let firstProduct = try await store.createProduct(
            ProductDraft(
                name: "Air Mineral",
                baseUnitLabel: "botol",
                sellingPriceRupiah: 4_000,
                barcode: "8991001"
            )
        )
        let boxUnit = try await store.createUnit(
            UnitDraft(
                productID: firstProduct.id,
                label: "Dus",
                factor: Quantity(thousandths: 24_000),
                sellingPriceRupiah: 88_000,
                barcode: "8995555"
            )
        )
        try await store.archiveUnit(id: boxUnit.id)

        // Before reuse: scanning the retired Dus barcode must NOT sell 1 botol of Air Mineral.
        let retiredResolution = await BarcodeSaleScanResolver.resolveSale(
            code: "8995555",
            fromCamera: true,
            barcodeStore: store,
            cartStore: store
        )
        XCTAssertFalse(retiredResolution.triggersSuccessBeep)
        guard case .invalid(let retiredMessage) = retiredResolution.outcome else {
            return XCTFail("expected invalid outcome for archived unit barcode, got \(String(describing: retiredResolution.outcome))")
        }
        XCTAssertTrue(retiredMessage.contains("Dus"), retiredMessage)
        let emptyCart = try await store.currentCart()
        XCTAssertTrue(emptyCart.isEmpty)

        // After another active product reuses "8995555", the active owner must win.
        let secondProduct = try await store.createProduct(
            ProductDraft(
                name: "Sabun Mandi",
                baseUnitLabel: "batang",
                sellingPriceRupiah: 6_000,
                barcode: "8995555"
            )
        )
        guard case .active(let matchedSummary) = try await store.matchBarcode("8995555") else {
            return XCTFail("expected active match for reused barcode")
        }
        XCTAssertEqual(matchedSummary.id, secondProduct.id)

        let activeResolution = await BarcodeSaleScanResolver.resolveSale(
            code: "8995555",
            fromCamera: true,
            barcodeStore: store,
            cartStore: store
        )
        XCTAssertTrue(activeResolution.triggersSuccessBeep)
        let updatedCart = try await store.currentCart()
        XCTAssertEqual(updatedCart.lines.count, 1)
        XCTAssertEqual(updatedCart.lines.first?.productID, secondProduct.id)
        XCTAssertEqual(updatedCart.lines.first?.unitLabel, "batang")
        XCTAssertEqual(updatedCart.total, Money(rupiah: 6_000))

        await store.close()
        _ = database
    }

    /// The read half of a sale scan never touches the cart, and the commit
    /// banner is built from the draft the write returned.
    func testSaleLookupPhaseNeverWritesAndTheCommitBannerComesFromTheDraft() async throws {
        let database = try makeTestDatabase()
        let store = try database.open()
        try await store.saveShop(makeShop())
        let codeA = "0089988662014"
        let codeArchived = "8990007777777"

        let productA = try await store.createProduct(
            ProductDraft(
                name: "Mi Goreng",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 3_500,
                barcode: codeA,
                openingQuantity: Quantity(thousandths: 40_000)
            )
        )
        let archived = try await store.createProduct(
            ProductDraft(
                name: "Kopi Lama",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 2_500,
                barcode: codeArchived
            )
        )
        try await store.archiveProduct(id: archived.id)

        guard case .sellable(let product, let linkedUnit) = await BarcodeSaleScanResolver.lookupSale(
            code: codeA,
            barcodeStore: store
        ) else {
            return XCTFail("an active base barcode must read as sellable")
        }
        XCTAssertEqual(product.id, productA.id)
        XCTAssertEqual(product.name, "Mi Goreng")
        XCTAssertEqual(linkedUnit.label, "bungkus")
        XCTAssertEqual(linkedUnit.saleStep, Quantity(thousandths: 1_000))
        XCTAssertEqual(linkedUnit.sellingPrice, Money(rupiah: 3_500))

        guard case .archived(let archivedProduct) = await BarcodeSaleScanResolver.lookupSale(
            code: codeArchived,
            barcodeStore: store
        ) else {
            return XCTFail("an archived product barcode must read as archived")
        }
        XCTAssertEqual(archivedProduct.name, "Kopi Lama")

        guard case .unknown = await BarcodeSaleScanResolver.lookupSale(
            code: "8990001122334",
            barcodeStore: store
        ) else {
            return XCTFail("an unregistered code must read as unknown")
        }

        guard case .failed(let message) = await BarcodeSaleScanResolver.lookupSale(
            code: "   ",
            barcodeStore: store
        ) else {
            return XCTFail("a blank code must read as failed")
        }
        XCTAssertEqual(message, "Kode barcode kosong.")

        // Nothing above wrote anything: the read phase is read-only.
        let cart = try await store.currentCart()
        XCTAssertTrue(cart.isEmpty)
        let connection = try database.rawConnection()
        defer { connection.close() }
        XCTAssertEqual(try connection.scalarInt("SELECT count(*) FROM cart_line"), 0)

        // The banner is built from the committed draft, not from the read.
        let draft = try await store.addToCart(
            productID: product.id,
            unitID: linkedUnit.id,
            quantityThousandths: linkedUnit.saleStep.thousandths
        )
        let resolution = BarcodeSaleScanResolver.addedResolution(
            product: product,
            linkedUnit: linkedUnit,
            draft: draft
        )
        XCTAssertTrue(resolution.triggersSuccessBeep)
        XCTAssertNil(resolution.errorMessage)
        guard case .added(let name, let qty, let unit, let cartQty, let lineCount, let record) = resolution.outcome else {
            return XCTFail("expected an added banner, got \(String(describing: resolution.outcome))")
        }
        XCTAssertEqual(name, "Mi Goreng")
        XCTAssertEqual(qty, "1")
        XCTAssertEqual(unit, "bungkus")
        XCTAssertEqual(cartQty, "1")
        XCTAssertEqual(lineCount, 1)
        XCTAssertEqual(record?.productID, product.id)
        XCTAssertEqual(record?.unitID, linkedUnit.id)
        XCTAssertEqual(record?.addedThousandths, 1_000)
        XCTAssertEqual(record?.unitPrice, Money(rupiah: 3_500))

        await store.close()
        _ = database
    }
}
