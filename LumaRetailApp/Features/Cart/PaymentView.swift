import SwiftUI
import LumaDomain
import LumaStore

/// D16 Pembayaran (Glacier Blue, `d16_pembayaran`): total tagihan, Tunai or
/// manually confirmed QRIS (or `Tanpa pembayaran` when total is `Rp0`), without
/// any cash-received or change calculator (Patra product decision seq 12508).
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
            VStack(spacing: 0) {
                header

                if let sale = model.savedSale {
                    savedView(sale)
                } else {
                    paymentForm
                }
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .interactiveDismissDisabled(model.isBusy)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let sale = model.savedSale {
                    savedFooter(sale)
                } else {
                    saveFooter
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

    // MARK: - Header & Footers

    private var header: some View {
        HStack(spacing: 8) {
            if model.savedSale == nil {
                GlacierCircleBackButton(accessibilityLabel: "Kembali ke Keranjang") {
                    dismiss()
                }
                .disabled(model.isBusy)
                .accessibilityIdentifier("payment-back")
            } else {
                Spacer()
                    .frame(width: LumaTheme.minimumHitTarget)
            }

            Spacer()

            Text("Pembayaran")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            Spacer()
                .frame(width: LumaTheme.minimumHitTarget)
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var saveFooter: some View {
        Button {
            Task { await model.save() }
        } label: {
            HStack(spacing: 8) {
                if model.isBusy {
                    ProgressView()
                        .tint(LumaTheme.onPrimary)
                }
                Text(model.buttonTitle)
            }
        }
        .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: 52))
        .disabled(!model.canSave)
        .accessibilityIdentifier("payment-save")
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(LumaTheme.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
        }
    }

    private func savedFooter(_ sale: Sale) -> some View {
        VStack(spacing: 10) {
            Button {
                showReceipt = true
            } label: {
                Text("Lihat struk")
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: 52))
            .accessibilityIdentifier("payment-open-receipt")

            Button {
                dismiss()
            } label: {
                Text("Selesai")
            }
            .buttonStyle(GlacierSecondaryPillButtonStyle(minHeight: 52))
            .accessibilityIdentifier("payment-done")
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(LumaTheme.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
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
                    zeroDuePanel
                } else {
                    methodTabs
                    methodPanel
                }

                if let errorMessage = model.errorMessage {
                    saveErrorBanner(errorMessage)
                }
            }
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 8)
            .padding(.bottom, LumaTheme.gutterLG)
        }
    }

    private var totalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text("Total tagihan")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                Spacer(minLength: 8)
                Text(MoneyDisplay.rupiah(model.total))
                    .font(LumaTheme.displayLGMobile.monospacedDigit())
                    .foregroundStyle(LumaTheme.navyInk)
                    .accessibilityIdentifier("payment-total")
            }

            if model.discountAmount.rupiah > 0 || model.isTaxed {
                Divider()
                    .overlay(LumaTheme.outlineVariant)

                if model.discountAmount.rupiah > 0 {
                    amountRow(
                        "Diskon",
                        value: Money(rupiah: -model.discountAmount.rupiah),
                        valueColor: LumaTheme.error
                    )
                }

                if model.isTaxed {
                    amountRow(
                        "PPN (\(PercentText.text(basisPoints: model.taxRateBasisPoints))%)",
                        value: model.taxAmount,
                        valueColor: LumaTheme.navyInk
                    )
                    .accessibilityIdentifier("payment-tax")
                }
            }
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
    }

    private func amountRow(_ label: String, value: Money, valueColor: Color) -> some View {
        HStack {
            Text(label)
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Spacer(minLength: 8)
            Text(MoneyDisplay.rupiah(value))
                .font(LumaTheme.bodyMD.monospacedDigit())
                .foregroundStyle(valueColor)
        }
    }

    private var pendingReviewNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Harga atau setelan PPN berubah.", systemImage: "exclamationmark.triangle.fill")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onWarningContainer)
            Text("Kembali ke keranjang dan konfirmasi total baru sebelum menyimpan pembayaran.")
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onWarningContainer)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glacierCard(
            background: LumaTheme.warningContainer,
            borderColor: LumaTheme.warning.opacity(0.35),
            radius: LumaTheme.radiusLG
        )
        .accessibilityIdentifier("payment-review-pending")
    }

    private var methodTabs: some View {
        HStack(spacing: 4) {
            ForEach(PaymentMethod.allCases, id: \.self) { option in
                methodTabButton(option)
            }
        }
        .padding(4)
        .background(
            LumaTheme.outlineVariant.opacity(0.6),
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Metode pembayaran")
        .accessibilityIdentifier("payment-method")
    }

    private func methodTabButton(_ option: PaymentMethod) -> some View {
        let isSelected = model.method == option
        return Button {
            model.selectMethod(option)
        } label: {
            Text(option.displayName)
                .font(LumaTheme.labelMD)
                .foregroundStyle(isSelected ? LumaTheme.navyInk : LumaTheme.onSurfaceVariant)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                            .fill(LumaTheme.surface)
                            .overlay(
                                RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                                    .stroke(LumaTheme.outlineVariant, lineWidth: 1)
                            )
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("payment-method-\(option.rawValue)")
    }

    @ViewBuilder
    private var methodPanel: some View {
        switch model.method {
        case .cash:
            cashPanel
        case .qris:
            qrisPanel
        }
    }

    /// PRD V1 & Patra decision seq 12508 (Point 3): direct cash confirmation
    /// without cash-received input, quick-amount buttons, or change row.
    private var cashPanel: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "banknote")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LumaTheme.onPrimaryContainer)
                .frame(width: 40, height: 40)
                .background(LumaTheme.primaryContainer, in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text("Pembayaran tunai")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                Text("Terima pembayaran tunai sebesar \(MoneyDisplay.rupiah(model.total)), lalu ketuk Simpan transaksi untuk mencatat penjualan.")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("payment-panel-cash")
    }

    private var qrisPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "qrcode")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(LumaTheme.onPrimaryContainer)
                    .frame(width: 40, height: 40)
                    .background(LumaTheme.primaryContainer, in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text("Konfirmasi QRIS manual")
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text("Tunjukkan stiker QRIS warung Anda. Luma tidak membuat QR atau memverifikasi pembayaran secara otomatis.")
                        .font(LumaTheme.bodyMD)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                }
            }

            Button {
                model.toggleQRISConfirmation()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: model.qrisConfirmed ? "checkmark.square.fill" : "square")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(model.qrisConfirmed ? LumaTheme.primary : LumaTheme.outline)
                    Text(model.qrisConfirmationLabel)
                        .font(LumaTheme.labelMD.monospacedDigit())
                        .foregroundStyle(LumaTheme.navyInk)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .glacierCard(
                    background: LumaTheme.surfaceVariant,
                    borderColor: model.qrisConfirmed ? LumaTheme.primary : LumaTheme.outlineVariant,
                    radius: LumaTheme.radiusMD
                )
                .contentShape(RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .accessibilityAddTraits(model.qrisConfirmed ? .isSelected : [])
            .accessibilityIdentifier("payment-qris-confirm")
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("payment-panel-qris")
    }

    private var zeroDuePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(LumaTheme.success)
                Text("Tanpa pembayaran")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
            }
            Text("Total tagihan Rp0 setelah diskon. Tidak perlu metode bayar dan transaksi dapat langsung disimpan.")
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("payment-zero-due")
    }

    private func saveErrorBanner(_ message: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(LumaTheme.error)
                Text(message)
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onErrorContainer)
                    .accessibilityIdentifier("payment-error")
            }

            Spacer(minLength: 8)

            Button {
                Task { await model.save() }
            } label: {
                Text("Coba lagi")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onError)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        LumaTheme.error,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .frame(minHeight: LumaTheme.minimumHitTarget)
            .contentShape(Rectangle())
            .disabled(!model.canSave)
            .accessibilityIdentifier("payment-retry")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.errorContainer,
            borderColor: LumaTheme.error.opacity(0.25),
            radius: LumaTheme.radiusLG
        )
    }

    // MARK: - Saved

    private func savedView(_ sale: Sale) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(LumaTheme.success)
                    .frame(width: 56, height: 56)
                    .background(LumaTheme.successContainer, in: Circle())

                Text("Transaksi tersimpan")
                    .font(LumaTheme.headlineMD)
                    .foregroundStyle(LumaTheme.navyInk)

                Text(sale.reference)
                    .font(LumaTheme.titleMD.monospacedDigit())
                    .foregroundStyle(LumaTheme.navyInk)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("payment-reference")

                Text(MoneyDisplay.rupiah(sale.total))
                    .font(LumaTheme.displayLGMobile.monospacedDigit())
                    .foregroundStyle(LumaTheme.navyInk)

                Text(sale.payment.method?.displayName ?? "Tanpa pembayaran")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onPrimaryContainer)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(LumaTheme.primaryContainer, in: Capsule())

                Text("Keranjang sudah dikosongkan. Buka struk untuk melihat rincian atau mencetak struk 58 mm.")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .glacierCard()
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 12)
            .padding(.bottom, LumaTheme.gutterLG)
        }
    }
}
