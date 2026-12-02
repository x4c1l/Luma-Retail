import Foundation
import LumaStore

/// Turns store failures into text the owner can act on.
///
/// Validation messages come from the store already written in Indonesian, so
/// they pass through unchanged. Infrastructure failures get the caller's
/// fallback sentence because retrying is the only useful action.
enum StoreErrorMessage {
    static func text(for error: Error, fallback: String) -> String {
        if let backupError = error as? BackupError {
            return backupError.userMessage
        }
        guard let storeError = error as? StoreError else {
            return fallback
        }
        switch storeError {
        case .invalidValue(let message):
            return message
        case .duplicateBarcode(let barcode):
            if barcode.isEmpty {
                return "Barcode sudah dipakai produk aktif lain."
            }
            return "Barcode \(barcode) sudah dipakai produk aktif lain."
        case .productNotFound:
            return "Produk tidak ditemukan. Muat ulang daftar produk."
        case .cartLineNotFound:
            return "Baris keranjang sudah tidak ada. Muat ulang keranjang."
        case .productNotSellable:
            return "Produk diarsipkan atau tidak punya satuan aktif. Pulihkan dulu untuk menjualnya."
        case .cartEmpty:
            return "Keranjang masih kosong."
        case .paymentMethodRequired:
            return "Pilih metode pembayaran dulu."
        case .manualConfirmationRequired:
            return "Konfirmasi dulu bahwa pembayaran QRIS sudah diterima."
        case .pricingReviewPending:
            return "Harga atau setelan PPN berubah. Periksa keranjang lalu konfirmasi total baru."
        case .incrementLockedByCart:
            return "Increment tidak bisa diubah selama produk ada di keranjang. Kosongkan barisnya dulu."
        case .unitNotFound:
            return "Satuan tidak ditemukan. Muat ulang detail produk."
        case .duplicateUnitLabel(let label):
            return "Satuan \(label) sudah ada di produk ini."
        case .unitInUseByCart:
            return "Satuan ini masih dipakai di keranjang. Kosongkan barisnya dulu."
        case .unitNotSellable(let label):
            return "Satuan \(label) diarsipkan atau tidak punya harga, jadi tidak bisa dijual."
        case .stockChangedSinceCount:
            return "Saldo berubah saat penghitungan. Periksa saldo terbaru lalu hitung ulang."
        case .saleNotFound:
            return "Penjualan tidak ditemukan. Muat ulang daftar penjualan."
        case .saleAlreadyVoided:
            return "Transaksi ini sudah dibatalkan."
        case .shopAlreadyExists:
            return "Toko sudah tersimpan di perangkat ini."
        case .shopNotConfigured:
            return "Profil toko belum selesai. Selesaikan pengaturan awal dulu."
        case .sqlite:
            return fallback
        }
    }
}
