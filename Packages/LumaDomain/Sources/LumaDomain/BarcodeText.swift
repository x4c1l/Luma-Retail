import Foundation

/// Barcode text rules shared by the camera, manual entry and the form
/// (CAT-02, Technical Requirements §5).
///
/// A barcode is text. Nothing here converts it to a number, so leading zeros
/// survive the trip from a scan or a keypad into the store.
public enum BarcodeText {
    /// Same bound the store's validator enforces.
    public static let maximumLength = 64

    /// Trims the outer whitespace of a scanned or typed code and returns it
    /// unchanged otherwise. Returns `nil` when the code is empty, longer than
    /// the store allows, or contains inner whitespace: the store rejects those,
    /// so the scan path must reject them first and show one clear message.
    public static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximumLength else { return nil }
        guard !trimmed.contains(where: \.isWhitespace) else { return nil }
        return trimmed
    }

    /// Whether the text is a usable code after normalization.
    public static func isValid(_ raw: String) -> Bool {
        normalize(raw) != nil
    }
}
