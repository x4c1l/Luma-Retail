import SwiftUI
import LumaDomain
import LumaStore

/// D16 Pembayaran: the payable total, Tunai or QRIS with manual QRIS
/// confirmation, the saving state and the saved reference.
///
/// Every decision lives in `PaymentModel`; this view renders it and forwards
/// taps, so no total or payment rule is computed here.
struct PaymentView: View {
    @StateObject private var model: PaymentModel

    private let cart: CartModel
    @Environment(\.dismiss) private var dismiss
    @State private var showReceipt = false

    init(cart: CartModel) {
        self.cart = cart
        _model = StateObject(wrappedValue: PaymentModel(cart: cart))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let sale = model.savedSale {
                    savedView(sale)
                } else {
                    paymentForm
                }
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Pembayaran")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                        .disabled(model.isBusy)
                }
            }
            .sheet(isPresented: $showReceipt) {
                if let sale = model.savedSale {
                    ReceiptView(
                        model: cart.receiptModel(for: sale),
                        onDone: {
                            showReceipt = false
                            dismiss()
                        }
                    )
                }
            }
        }
    }

    // MARK: - Form

    private var paymentForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                totalCard

                if model.isReviewPending {
                    pendingReviewNotice
                }

                if model.isZeroDue {
                    Text("Total nol disimpan tanpa metode pembayaran dan tanpa uang diterima.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))
                } else {
                    methodSection
                }

                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                        .accessibilityIdentifier("payment-error")
                }

                Button {
                    Task { await model.save() }
                } label: {
                    HStack(spacing: 8) {
                        if model.isBusy {
                            ProgressView()
                        }
                        Text(model.buttonTitle)
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("payment-save")
                .disabled(!model.canSave)

                Text("Penyimpanan berjalan lokal. Kalau gagal, keranjang tetap utuh dan bisa dicoba lagi.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }
            .padding(16)
        }
    }

    private var totalCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Total dibayar")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
            if model.discountAmount.rupiah > 0 {
                amountRow("Diskon", value: Money(rupiah: -model.discountAmount.rupiah))
            }
            if model.isTaxed {
                amountRow(
                    "PPN (\(PercentText.text(basisPoints: model.taxRateBasisPoints))%)",
                    value: model.taxAmount
                )
            }
            Text(MoneyDisplay.rupiah(model.total))
                .font(.largeTitle.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
                .accessibilityIdentifier("payment-total")
            Text("\(model.lineCount) baris di keranjang")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    private var pendingReviewNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Harga atau setelan PPN berubah.", systemImage: "exclamationmark.triangle")
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
            Text("Tutup layar ini dan konfirmasi total baru di keranjang sebelum dibayar.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(LumaTheme.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.amber.opacity(0.35))
        )
    }

    private func amountRow(_ label: String, value: Money) -> some View {
        HStack {
            Text(label)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
            Spacer(minLength: 8)
            Text(MoneyDisplay.rupiah(value))
                .font(LumaTheme.helper.monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
        }
    }

    private var methodSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Metode pembayaran")
                .font(LumaTheme.body.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)

            Picker(
                "Metode pembayaran",
                selection: Binding(
                    get: { model.method },
                    set: { model.selectMethod($0) }
                )
            ) {
                ForEach(PaymentMethod.allCases, id: \.self) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.isBusy)
            .accessibilityLabel("Metode pembayaran")
            .accessibilityIdentifier("payment-method")

            switch model.method {
            case .cash:
                Text("Transaksi disimpan saat tombol di bawah ditekan.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
            case .qris:
                VStack(alignment: .leading, spacing: 8) {
                    Text("Pastikan pembayaran QRIS sudah diterima di aplikasi toko. Luma tidak membuat QR dan tidak mengecek otomatis.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))

                    Toggle(isOn: $model.qrisConfirmed) {
                        Text("Pembayaran QRIS sudah diterima")
                            .font(LumaTheme.body)
                    }
                    .tint(LumaTheme.forest)
                    .disabled(model.isBusy)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
                }
            }
        }
        .padding(16)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
    }

    // MARK: - Saved

    private func savedView(_ sale: Sale) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(LumaTheme.forest)

            Text("Penjualan tersimpan")
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)

            Text(sale.reference)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
                .textSelection(.enabled)
                .accessibilityIdentifier("payment-reference")

            Text(MoneyDisplay.rupiah(sale.total))
                .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink.opacity(0.8))

            Text("Keranjang sudah dikosongkan. Struk bisa dibuka sekarang; cetak masuk tahap berikutnya.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
                .multilineTextAlignment(.center)

            Button("Lihat struk") { showReceipt = true }
                .accessibilityIdentifier("payment-open-receipt")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)

            Button("Selesai") { dismiss() }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
