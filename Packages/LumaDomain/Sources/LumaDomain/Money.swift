/// Money in whole Indonesian rupiah (IDR).
///
/// Business rules keep posted money in whole rupiah integers. This type is a
/// portable value object with no platform imports; rounding, discounts and tax
/// calculations belong to later stories.
public struct Money: Equatable, Comparable, Sendable {
    /// Amount in whole rupiah.
    public let rupiah: Int64

    public init(rupiah: Int64) {
        self.rupiah = rupiah
    }

    public static let zero = Money(rupiah: 0)

    public var isZero: Bool { rupiah == 0 }

    public func adding(_ other: Money) -> Money {
        Money(rupiah: rupiah + other.rupiah)
    }

    public func subtracting(_ other: Money) -> Money {
        Money(rupiah: rupiah - other.rupiah)
    }

    public static func < (lhs: Money, rhs: Money) -> Bool {
        lhs.rupiah < rhs.rupiah
    }
}
