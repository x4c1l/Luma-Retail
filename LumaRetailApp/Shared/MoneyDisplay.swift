import Foundation
import LumaDomain

/// Indonesian money display for the app.
///
/// The rule lives in `LumaDomain.MoneyText` so the negative case, including the
/// sign position on a receipt, is covered by Linux tests. This file is the thin
/// app-facing alias.
enum MoneyDisplay {
    static func rupiah(_ money: Money) -> String {
        MoneyText.rupiah(money)
    }

    static func compactRupiah(_ money: Money) -> String {
        MoneyText.compactRupiah(money)
    }

    static func grouped(_ value: Int) -> String {
        MoneyText.grouped(value)
    }
}
