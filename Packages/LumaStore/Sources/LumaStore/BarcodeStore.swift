import Foundation

/// What a scanned or typed code resolves to (CAT-02, SCN-01).
///
/// The camera layer only produces text; this lookup decides the meaning, so the
/// decision stays testable without a camera.
public enum BarcodeMatch: Equatable, Sendable {
    /// An active product holds this code.
    case active(ProductSummary)
    /// The code belongs to an archived product. It must not be sold until the
    /// product is restored.
    case archived(ProductSummary)
    /// No product in this shop holds the code.
    case unknown
}

/// Barcode lookup behind the scan screen.
///
/// `LumaStore` is the only conformance: the scan path reads through the single
/// connection and never writes.
public protocol BarcodeStore: Sendable {
    /// Resolves an exact barcode text to its product. Leading zeros are part of
    /// the text, never a number to parse. An active product wins over an
    /// archived one holding the same code.
    func matchBarcode(_ code: String) async throws -> BarcodeMatch
}
