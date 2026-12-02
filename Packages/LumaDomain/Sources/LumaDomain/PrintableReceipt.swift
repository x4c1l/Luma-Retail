import Foundation

/// Transport-independent printable receipt built strictly from saved sale
/// snapshots (or the D19 synthetic sample). Formatting lives here so 58 mm
/// wrapping and layout can be tested on Linux without CoreBluetooth or UIKit.
public struct PrintableReceipt: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public let productName: String
        public let quantityAndUnitText: String
        public let lineTotalText: String

        public init(
            productName: String,
            quantityAndUnitText: String,
            lineTotalText: String
        ) {
            self.productName = productName
            self.quantityAndUnitText = quantityAndUnitText
            self.lineTotalText = lineTotalText
        }
    }

    public let shopName: String
    public let headerLines: [String]
    public let reference: String
    public let dateText: String
    public let isVoided: Bool
    public let voidedAtText: String?
    public let voidReason: String?
    public let lines: [Line]
    public let subtotalText: String
    public let discountLabel: String?
    public let discountAmountText: String?
    public let taxLabel: String?
    public let taxAmountText: String?
    public let totalText: String
    public let paymentMethodText: String
    public let footerLines: [String]

    public init(
        shopName: String,
        headerLines: [String] = [],
        reference: String,
        dateText: String,
        isVoided: Bool = false,
        voidedAtText: String? = nil,
        voidReason: String? = nil,
        lines: [Line],
        subtotalText: String,
        discountLabel: String? = nil,
        discountAmountText: String? = nil,
        taxLabel: String? = nil,
        taxAmountText: String? = nil,
        totalText: String,
        paymentMethodText: String,
        footerLines: [String] = []
    ) {
        self.shopName = shopName
        self.headerLines = headerLines
        self.reference = reference
        self.dateText = dateText
        self.isVoided = isVoided
        self.voidedAtText = voidedAtText
        self.voidReason = voidReason
        self.lines = lines
        self.subtotalText = subtotalText
        self.discountLabel = discountLabel
        self.discountAmountText = discountAmountText
        self.taxLabel = taxLabel
        self.taxAmountText = taxAmountText
        self.totalText = totalText
        self.paymentMethodText = paymentMethodText
        self.footerLines = footerLines
    }

    /// Splits a multiline header or footer into non-empty trimmed lines.
    public static func splitLines(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        return raw
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// Formats a `PrintableReceipt` into fixed-column 58 mm thermal lines.
///
/// Long product names, headers, and footers wrap at word boundaries within
/// `columns`, while Rupiah amounts stay intact and right-aligned on a single
/// line so totals remain readable.
public enum Thermal58mmFormatter {
    public static let defaultColumns = 32

    public static func renderLines(
        _ receipt: PrintableReceipt,
        columns: Int = defaultColumns
    ) -> [String] {
        let width = max(columns, 16)
        let rule = String(repeating: "-", count: width)
        var output: [String] = []

        output.append(contentsOf: wrapCentered(receipt.shopName, width: width))
        for headerLine in receipt.headerLines {
            output.append(contentsOf: wrapCentered(headerLine, width: width))
        }
        output.append(contentsOf: wrapLeft(receipt.reference, width: width))
        output.append(contentsOf: wrapLeft(receipt.dateText, width: width))

        if receipt.isVoided {
            output.append(contentsOf: wrapCentered("*** BATAL ***", width: width))
            if let voidedAtText = receipt.voidedAtText {
                output.append(contentsOf: wrapLeft("Batal: \(voidedAtText)", width: width))
            }
            if let voidReason = receipt.voidReason, !voidReason.isEmpty {
                output.append(contentsOf: wrapLeft("Alasan: \(voidReason)", width: width))
            }
        }

        output.append(rule)

        for line in receipt.lines {
            output.append(contentsOf: formatItemRow(
                name: line.productName,
                amount: line.lineTotalText,
                width: width
            ))
            output.append(contentsOf: wrapLeft(line.quantityAndUnitText, width: width))
        }

        output.append(rule)
        output.append(contentsOf: formatAmountRow(
            label: "Subtotal",
            value: receipt.subtotalText,
            width: width
        ))

        if let discountLabel = receipt.discountLabel,
           let discountAmountText = receipt.discountAmountText {
            output.append(contentsOf: formatAmountRow(
                label: discountLabel,
                value: discountAmountText,
                width: width
            ))
        }

        if let taxLabel = receipt.taxLabel,
           let taxAmountText = receipt.taxAmountText {
            output.append(contentsOf: formatAmountRow(
                label: taxLabel,
                value: taxAmountText,
                width: width
            ))
        }

        output.append(contentsOf: formatAmountRow(
            label: "Total",
            value: receipt.totalText,
            width: width
        ))
        output.append(contentsOf: formatAmountRow(
            label: "Bayar",
            value: receipt.paymentMethodText,
            width: width
        ))

        if !receipt.footerLines.isEmpty {
            output.append(rule)
            for footerLine in receipt.footerLines {
                output.append(contentsOf: wrapCentered(footerLine, width: width))
            }
        }

        return output
    }

    /// Wraps `name` so the amount stays intact on the right of the first line
    /// when it fits, or on its own right-aligned line when `name` is long.
    private static func formatItemRow(name: String, amount: String, width: Int) -> [String] {
        let wrapped = wrapLeft(name, width: width)
        guard let first = wrapped.first else {
            return [rightAligned(amount, width: width)]
        }
        if wrapped.count == 1 && first.count + 1 + amount.count <= width {
            let spaces = width - first.count - amount.count
            return [first + String(repeating: " ", count: spaces) + amount]
        }
        return wrapped + [rightAligned(amount, width: width)]
    }

    private static func formatAmountRow(label: String, value: String, width: Int) -> [String] {
        if label.count + 1 + value.count <= width {
            let spaces = width - label.count - value.count
            return [label + String(repeating: " ", count: spaces) + value]
        }
        return wrapLeft(label, width: width) + [rightAligned(value, width: width)]
    }

    private static func rightAligned(_ text: String, width: Int) -> String {
        guard text.count < width else { return text }
        return String(repeating: " ", count: width - text.count) + text
    }

    private static func wrapCentered(_ text: String, width: Int) -> [String] {
        wrapLeft(text, width: width).map { line in
            guard line.count < width else { return line }
            let leftPad = (width - line.count) / 2
            return String(repeating: " ", count: leftPad) + line
        }
    }

    static func wrapLeft(_ text: String, width: Int) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var lines: [String] = []
        var current = ""

        for rawWord in trimmed.split(whereSeparator: \.isWhitespace) {
            let word = String(rawWord)
            if current.isEmpty {
                if word.count <= width {
                    current = word
                } else {
                    lines.append(contentsOf: chunkWord(word, width: width))
                }
            } else if current.count + 1 + word.count <= width {
                current += " " + word
            } else {
                lines.append(current)
                if word.count <= width {
                    current = word
                } else {
                    let chunks = chunkWord(word, width: width)
                    lines.append(contentsOf: chunks.dropLast())
                    current = chunks.last ?? ""
                }
            }
        }
        if !current.isEmpty {
            lines.append(current)
        }
        return lines
    }

    private static func chunkWord(_ word: String, width: Int) -> [String] {
        var result: [String] = []
        var index = word.startIndex
        while index < word.endIndex {
            let end = word.index(index, offsetBy: width, limitedBy: word.endIndex) ?? word.endIndex
            result.append(String(word[index..<end]))
            index = end
        }
        return result
    }
}
