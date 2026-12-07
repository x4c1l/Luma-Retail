import CSQLite
import Foundation
import LumaDomain

// Barcode lookup for the scan screen (SCN-01, CAT-02, CAT-03).
//
// One read on the existing connection. The code is matched as text, so leading
// zeros are preserved, and nothing is written: scanning never changes stock or
// the catalog. Active barcode mappings take precedence over retired ones from
// archived products or archived alternative units.
extension LumaStore {
    public func matchBarcode(_ code: String) async throws -> BarcodeMatch {
        switch try await matchScanTarget(code) {
        case .active(let product, _):
            return .active(product)
        case .archived(let product):
            return .archived(product)
        case .unknown:
            return .unknown
        }
    }

    public func matchScanTarget(_ code: String) async throws -> BarcodeScanMatch {
        guard let normalized = try ProductValidator.normalizedBarcode(code) else {
            throw StoreError.invalidValue("Kode barcode kosong.")
        }

        let statement = try connection.prepare("""
            SELECT p.id, p.name, base_u.selling_price_rupiah,
                   COALESCE(b.quantity_thousandths, 0), base_u.label, base_u.id,
                   p.base_increment_thousandths, p.is_active, bc.text,
                   linked_u.id, linked_u.label, linked_u.factor_thousandths,
                   linked_u.is_base, linked_u.selling_price_rupiah,
                   linked_u.is_active, bc.is_active
            FROM barcode bc
            JOIN product p ON p.id = bc.product_id
            JOIN product_unit base_u ON base_u.product_id = p.id AND base_u.is_base = 1
            JOIN product_unit linked_u ON linked_u.id = bc.product_unit_id
            LEFT JOIN stock_balance b ON b.product_id = p.id
            WHERE bc.text = ?
            ORDER BY bc.is_active DESC, p.is_active DESC, linked_u.is_active DESC,
                     p.name COLLATE NOCASE, p.id
            LIMIT 1
            """)
        try statement.bindText(normalized, at: 1)

        guard try statement.step(),
              let rawID = statement.columnText(0),
              let id = UUID(uuidString: rawID)
        else {
            return .unknown
        }

        let baseIncrement = Quantity(thousandths: statement.columnInt64(6))
        let summary = ProductSummary(
            id: id,
            name: statement.columnText(1) ?? "",
            sellingPrice: Money(rupiah: statement.columnInt64(2)),
            balance: Quantity(thousandths: statement.columnInt64(3)),
            baseUnitID: try LumaStore.requireUUID(statement.columnText(5)),
            baseUnitLabel: statement.columnText(4) ?? "",
            baseIncrement: baseIncrement,
            isActive: statement.columnInt64(7) == 1,
            barcode: statement.columnText(8)
        )
        guard summary.isActive else {
            return .archived(summary)
        }

        let linkedUnitID = try LumaStore.requireUUID(statement.columnText(9))
        let linkedIsBase = statement.columnInt64(12) == 1
        let linkedPrice: Money? = statement.isNull(13)
            ? nil
            : Money(rupiah: statement.columnInt64(13))
        let linkedIsActive = statement.columnInt64(14) == 1 && statement.columnInt64(15) == 1
        let saleStep = linkedIsBase
            ? baseIncrement
            : Quantity(thousandths: UnitMath.thousandthsPerUnit)

        let linkedUnit = BarcodeLinkedUnit(
            id: linkedUnitID,
            label: statement.columnText(10) ?? summary.baseUnitLabel,
            factor: Quantity(thousandths: statement.columnInt64(11)),
            isBase: linkedIsBase,
            sellingPrice: linkedPrice,
            isActive: linkedIsActive,
            saleStep: saleStep
        )
        return .active(product: summary, linkedUnit: linkedUnit)
    }
}

/// Result of the read half of a D12 `.sale` scan: catalog lookup only.
///
/// The cart write is deliberately not part of it. `ScanFlowController` owns the
/// commit boundary, because only it knows whether the scan screen that asked is
/// still live after this read awaited SQLite.
public enum BarcodeSaleScanLookup: Equatable, Sendable {
    /// The code maps to an active product and one sellable linked unit.
    case sellable(product: ProductSummary, linkedUnit: BarcodeLinkedUnit)
    case archived(product: ProductSummary)
    case unknown
    /// The catalog read itself failed.
    case failed(message: String)
}

/// Portable D12 `.sale` barcode-to-cart coordinator shared between `ScanModel`
/// and Linux `LumaStoreTests`, guaranteeing one linked-unit addition and one
/// success-beep signal strictly after the cart write succeeds.
public enum BarcodeSaleScanResolver {
    /// Reads the catalog for one sale scan. Never writes and never beeps.
    public static func lookupSale(
        code: String,
        barcodeStore: any BarcodeStore,
        formatError: (Error, String) -> String = defaultErrorText
    ) async -> BarcodeSaleScanLookup {
        do {
            switch try await barcodeStore.matchScanTarget(code) {
            case .active(let product, let linkedUnit):
                return .sellable(product: product, linkedUnit: linkedUnit)
            case .archived(let product):
                return .archived(product: product)
            case .unknown:
                return .unknown
            }
        } catch {
            return .failed(message: formatError(error, "Kode gagal diperiksa. Coba lagi."))
        }
    }

    /// Builds Stitch `#scan-match` from a cart draft that already holds the
    /// committed unit. Pure: it only reads the draft it is given.
    public static func addedResolution(
        product: ProductSummary,
        linkedUnit: BarcodeLinkedUnit,
        draft: CartDraft
    ) -> ScanSessionResolution {
        let matchedLine = draft.lines.first {
            $0.productID == product.id && $0.productUnitID == linkedUnit.id
        }
        let cartQuantityText = matchedLine?.quantity.displayText
            ?? linkedUnit.saleStep.displayText
        let unitPrice = matchedLine?.unitPrice
            ?? linkedUnit.sellingPrice
            ?? product.sellingPrice
        return ScanSessionResolution(
            outcome: .added(
                name: product.name,
                quantityText: linkedUnit.saleStep.displayText,
                unitLabel: linkedUnit.label,
                cartQuantityText: cartQuantityText,
                cartLineCount: draft.lines.count,
                record: ScanAddedRecord(
                    productID: product.id,
                    unitID: linkedUnit.id,
                    addedThousandths: linkedUnit.saleStep.thousandths,
                    unitPrice: unitPrice
                )
            ),
            errorMessage: nil,
            triggersSuccessBeep: true
        )
    }

    public static func resolveSale(
        code: String,
        fromCamera: Bool,
        barcodeStore: any BarcodeStore,
        cartStore: any CartStore,
        formatError: (Error, String) -> String = defaultErrorText
    ) async -> ScanSessionResolution {
        await resolveSale(
            code: code,
            fromCamera: fromCamera,
            barcodeStore: barcodeStore,
            formatError: formatError
        ) { product, linkedUnit in
            do {
                let draft = try await cartStore.addToCart(
                    productID: product.id,
                    unitID: linkedUnit.id,
                    quantityThousandths: linkedUnit.saleStep.thousandths
                )
                return .added(draft)
            } catch {
                return .failed(
                    formatError(error, "Produk gagal ditambahkan ke keranjang.")
                )
            }
        }
    }

    public static func resolveSale(
        code: String,
        fromCamera: Bool,
        barcodeStore: any BarcodeStore,
        formatError: (Error, String) -> String = defaultErrorText,
        addLinkedUnit: (ProductSummary, BarcodeLinkedUnit) async -> ScanCartAddOutcome
    ) async -> ScanSessionResolution {
        switch await lookupSale(code: code, barcodeStore: barcodeStore, formatError: formatError) {
        case .sellable(let product, let linkedUnit):
            switch await addLinkedUnit(product, linkedUnit) {
            case .failed(let message):
                return ScanSessionResolution(
                    outcome: .invalid(message: message),
                    errorMessage: message,
                    triggersSuccessBeep: false
                )
            case .added(let draft):
                return addedResolution(product: product, linkedUnit: linkedUnit, draft: draft)
            }

        case .archived(let product):
            return ScanSessionResolution(
                outcome: .archived(name: product.name),
                errorMessage: nil,
                triggersSuccessBeep: false
            )

        case .unknown:
            return ScanSessionResolution(
                outcome: .unknown(code: code),
                errorMessage: nil,
                triggersSuccessBeep: false
            )

        case .failed(let message):
            return ScanSessionResolution(
                outcome: fromCamera ? nil : .invalid(message: message),
                errorMessage: message,
                triggersSuccessBeep: false
            )
        }
    }

    public static func defaultErrorText(for error: Error, fallback: String) -> String {
        guard let storeError = error as? StoreError else { return fallback }
        switch storeError {
        case .invalidValue(let message):
            return message
        case .productNotSellable:
            return "Produk diarsipkan atau tidak punya satuan aktif. Pulihkan dulu untuk menjualnya."
        case .unitNotSellable(let label):
            return "Satuan \(label) diarsipkan atau tidak punya harga, jadi tidak bisa dijual."
        case .unitNotFound:
            return "Satuan tidak ditemukan. Muat ulang detail produk."
        case .productNotFound:
            return "Produk tidak ditemukan. Muat ulang daftar produk."
        case .shopNotConfigured:
            return "Profil toko belum selesai. Selesaikan pengaturan awal dulu."
        default:
            return fallback
        }
    }
}
