import SwiftUI
import LumaDomain
import LumaStore

/// D18 Detail Penjualan (`d18_detail_penjualan/code.html` Glacier Blue):
/// - Header with circular back/close button, `Detail Penjualan` title, and
///   `Struk` pill button opening D17 `ReceiptView`.
/// - Deep Glacier transaction hero card (`#TRX · HH:mm`, `Tunai · Lunas` /
///   `QRIS · Lunas` / `Batal`, stored total, full timestamp).
/// - Stored line items and conditional discount/PPN breakdown without any
///   cash-received or change row (Patra product decision seq 12508).
/// - Real `PrinterManager` status & reprint action (no manual demo controls).
/// - Full-void section (`SAL-06`) with Stitch preset reason chips + custom
///   reason field, automatic stock-return / outside-app refund notice, sticky
///   destructive `Batalkan transaksi ini` CTA, and explicit confirmation sheet.
struct SaleDetailView: View {
    @StateObject private var model: SaleDetailModel
    @EnvironmentObject private var printerManager: PrinterManager
    let onDone: () -> Void

    @State private var showReceipt = false
    @State private var showVoidConfirm = false
    @State private var didResetPrintOutcome = false
    @FocusState private var reasonFieldFocused: Bool

    init(model: SaleDetailModel, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header

                Group {
                    if let sale = model.sale {
                        detail(sale)
                    } else if model.isLoading {
                        ProgressView("Memuat penjualan…")
                            .tint(LumaTheme.primary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        unavailable
                    }
                }
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .interactiveDismissDisabled(model.isVoiding)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let sale = model.sale, sale.status == .paid, !reasonFieldFocused {
                    voidFooter
                }
            }
            .sheet(isPresented: $showReceipt) {
                ReceiptView(model: model.receiptModel(), onDone: { showReceipt = false })
            }
            .sheet(isPresented: $showVoidConfirm) {
                VoidConfirmationView(model: model) {
                    showVoidConfirm = false
                }
            }
        }
        .task {
            if !didResetPrintOutcome {
                didResetPrintOutcome = true
                printerManager.clearPrintOutcome()
            }
            await model.load()
        }
    }

    // MARK: - Header (`d18_detail_penjualan/code.html:109-118`)

    private var header: some View {
        HStack(spacing: 8) {
            GlacierCircleBackButton(accessibilityLabel: "Kembali ke Penjualan") {
                reasonFieldFocused = false
                onDone()
            }
            .disabled(model.isVoiding)
            .accessibilityIdentifier("sale-detail-close")

            Spacer(minLength: 4)

            Text("Detail Penjualan")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 4)

            if reasonFieldFocused {
                GlacierKeyboardDoneButton(accessibilityIdentifier: "sale-detail-keyboard-done") {
                    reasonFieldFocused = false
                }
            } else if model.sale != nil {
                Button {
                    showReceipt = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Struk")
                            .font(LumaTheme.labelSM)
                    }
                    .foregroundStyle(LumaTheme.primary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
                    .background(
                        Capsule()
                            .fill(LumaTheme.surface)
                            .shadow(color: LumaTheme.navyInk.opacity(0.05), radius: 4, x: 0, y: 2)
                    )
                    .overlay(
                        Capsule()
                            .stroke(LumaTheme.outlineVariant, lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Lihat struk")
                .accessibilityIdentifier("sale-detail-open-receipt")
            } else {
                Spacer()
                    .frame(width: LumaTheme.minimumHitTarget)
            }
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    // MARK: - Body

    private func detail(_ sale: Sale) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heroCard(sale)

                if let record = sale.void {
                    voidedBanner(sale: sale, record: record)
                }

                lineItemsCard(sale)

                reprintStatusCard(sale)

                if sale.status == .paid {
                    fullVoidSection(sale)
                }
            }
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 4)
            .padding(.bottom, LumaTheme.gutterLG)
        }
    }

    // MARK: - Transaction Hero (`d18_detail_penjualan/code.html:121-128`)

    private func heroCard(_ sale: Sale) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text("\(sale.reference) · \(ProductFormat.hourMinute(sale.occurredAt))")
                    .font(LumaTheme.monoReceipt.monospacedDigit())
                    .foregroundStyle(LumaTheme.primaryContainer)
                    .lineLimit(1)
                    .accessibilityIdentifier("sale-detail-reference")

                Spacer(minLength: 4)

                Text(model.heroStatusBadgeText)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(
                        sale.isVoided ? LumaTheme.onErrorContainer : LumaTheme.onPrimary
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        sale.isVoided
                            ? LumaTheme.errorContainer
                            : LumaTheme.onPrimary.opacity(0.15),
                        in: Capsule()
                    )
                    .accessibilityIdentifier("sale-detail-status")
            }

            Text(MoneyDisplay.rupiah(sale.total))
                .font(LumaTheme.displayLG.monospacedDigit())
                .foregroundStyle(LumaTheme.onPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityIdentifier("sale-detail-total")

            Text(ProductFormat.date(sale.occurredAt))
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.primaryContainer)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
                .fill(LumaTheme.primary)
                .shadow(color: LumaTheme.navyInk.opacity(0.08), radius: 10, x: 0, y: 4)
        )
    }

    // MARK: - Voided Audit Banner (`SAL-06`)

    private func voidedBanner(sale: Sale, record: SaleVoid) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(LumaTheme.error)
                    .accessibilityHidden(true)

                Text("Transaksi dibatalkan")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.onErrorContainer)
            }

            voidFactRow("Waktu batal", ProductFormat.date(record.voidedAt))
            voidFactRow("Alasan", record.reason)
            voidFactRow("Stok dikembalikan", model.stockReturnSummary)

            Text("Struk dan nominal asli tetap tersimpan sebagai jejak audit. Transaksi ini tidak dapat dibatalkan ulang.")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onErrorContainer.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.errorContainer,
            borderColor: LumaTheme.error.opacity(0.25),
            radius: LumaTheme.radiusXL
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sale-detail-void-banner")
    }

    private func voidFactRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onErrorContainer.opacity(0.85))
            Spacer(minLength: 8)
            Text(value)
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onErrorContainer)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - Line Items & Stored Totals (`d18_detail_penjualan/code.html:130-146`)

    private func lineItemsCard(_ sale: Sale) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(sale.lines.enumerated()), id: \.element.id) { index, line in
                if index > 0 {
                    cardDivider
                }
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.productName)
                            .font(LumaTheme.titleMD)
                            .foregroundStyle(LumaTheme.navyInk)
                        Text(
                            "\(line.displayQuantity.displayText) \(line.unitLabel) x \(MoneyDisplay.rupiah(line.unitPrice))"
                        )
                        .font(LumaTheme.labelSM.monospacedDigit())
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                    }

                    Spacer(minLength: 8)

                    Text(MoneyDisplay.rupiah(line.lineGross))
                        .font(LumaTheme.titleMD.monospacedDigit())
                        .foregroundStyle(LumaTheme.navyInk)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
            }

            if sale.hasDiscount || sale.hasTax {
                cardDivider

                VStack(spacing: 6) {
                    if sale.hasDiscount {
                        breakdownRow(
                            "Subtotal",
                            MoneyDisplay.rupiah(sale.subtotal),
                            valueColor: LumaTheme.navyInk
                        )
                        breakdownRow(
                            "Diskon",
                            MoneyDisplay.rupiah(Money(rupiah: -sale.discountAmount.rupiah)),
                            valueColor: LumaTheme.error
                        )
                    }

                    if sale.hasTax {
                        breakdownRow(
                            "Sebelum PPN",
                            MoneyDisplay.rupiah(sale.taxBase),
                            valueColor: LumaTheme.navyInk
                        )
                        breakdownRow(
                            "PPN",
                            MoneyDisplay.rupiah(sale.taxAmount),
                            valueColor: LumaTheme.navyInk
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(LumaTheme.surfaceVariant.opacity(0.6))
            }

            cardDivider

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sale.payment.method?.displayName ?? "Tanpa pembayaran")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                Spacer(minLength: 8)
                Text(MoneyDisplay.rupiah(sale.payment.amount))
                    .font(LumaTheme.titleMD.monospacedDigit())
                    .foregroundStyle(LumaTheme.navyInk)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(LumaTheme.surfaceVariant.opacity(0.35))
        }
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
        .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
    }

    private func breakdownRow(_ label: String, _ value: String, valueColor: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Spacer(minLength: 8)
            Text(value)
                .font(LumaTheme.labelMD.monospacedDigit())
                .foregroundStyle(valueColor)
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(LumaTheme.outlineVariant)
            .frame(height: 1)
    }

    // MARK: - Real Printer Status & Reprint Card (seq 12508: no manual demo toggle)

    @ViewBuilder
    private func reprintStatusCard(_ sale: Sale) -> some View {
        if case .failed(let message, let shouldCheckPaper) = printerManager.lastPrintOutcome {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(LumaTheme.warning)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(message)
                            .font(LumaTheme.labelMD)
                            .foregroundStyle(LumaTheme.onWarningContainer)
                        Text(
                            shouldCheckPaper
                                ? "Periksa kertas dan daya printer sebelum mencoba ulang. Penjualan tetap tersimpan."
                                : "Penjualan tetap tersimpan dan bisa dicetak ulang."
                        )
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onWarningContainer)
                    }
                }

                reprintActionButton(
                    sale: sale,
                    title: "Coba cetak lagi",
                    prominentOnWarning: true
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glacierCard(
                background: LumaTheme.warningContainer,
                borderColor: LumaTheme.warning.opacity(0.25),
                radius: LumaTheme.radiusXL
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sale-detail-print-status")
        } else {
            HStack(spacing: 12) {
                Image(systemName: leadingPrintSymbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(leadingPrintSymbolColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(printStatusTitle)
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    if let subtitle = printStatusSubtitle {
                        Text(subtitle)
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                    }
                }

                Spacer(minLength: 8)

                reprintActionButton(
                    sale: sale,
                    title: "Cetak ulang struk",
                    prominentOnWarning: false
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glacierCard(radius: LumaTheme.radiusXL)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sale-detail-print-status")
        }
    }

    private var leadingPrintSymbol: String {
        if case .sentUnconfirmed = printerManager.lastPrintOutcome {
            return "paperplane.circle"
        }
        return "printer"
    }

    private var leadingPrintSymbolColor: Color {
        if printerManager.lastPrintOutcome != nil || printerManager.isReady {
            return LumaTheme.glacierActive
        }
        return LumaTheme.onSurfaceVariant
    }

    private var printStatusTitle: String {
        if printerManager.isPrinting {
            return "Mengirim struk ke printer…"
        }
        switch printerManager.lastPrintOutcome {
        case .confirmed(_, let message):
            return message
        case .sentUnconfirmed(_, let message):
            return message
        case .failed, nil:
            return printerManager.isReady ? "Printer 58 mm siap" : "Printer belum tersambung"
        }
    }

    private var printStatusSubtitle: String? {
        if printerManager.isPrinting {
            return printerManager.settingsRowDetail
        }
        switch printerManager.lastPrintOutcome {
        case .confirmed, .sentUnconfirmed, .failed:
            return nil
        case nil:
            if printerManager.isReady {
                return printerManager.settingsRowDetail
            }
            return "Sambungkan printer 58 mm di Pengaturan > Printer untuk cetak ulang."
        }
    }

    private func reprintActionButton(
        sale: Sale,
        title: String,
        prominentOnWarning: Bool
    ) -> some View {
        let canPrint = printerManager.isReady && !printerManager.isPrinting
        return Button {
            Task { await printerManager.printReceipt(for: sale) }
        } label: {
            Group {
                if printerManager.isPrinting {
                    ProgressView()
                        .tint(prominentOnWarning ? LumaTheme.onPrimary : LumaTheme.onPrimaryContainer)
                } else {
                    Text(title)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(
                            prominentOnWarning
                                ? LumaTheme.onPrimary
                                : (canPrint ? LumaTheme.onPrimaryContainer : LumaTheme.onSurfaceVariant.opacity(0.6))
                        )
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: prominentOnWarning ? .infinity : nil, minHeight: 40)
            .background(
                RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                    .fill(
                        prominentOnWarning
                            ? LumaTheme.primary.opacity(canPrint ? 1 : 0.45)
                            : (canPrint ? LumaTheme.primaryContainer : LumaTheme.surfaceVariant)
                    )
            )
        }
        .buttonStyle(.plain)
        .frame(minHeight: LumaTheme.minimumHitTarget)
        .contentShape(Rectangle())
        .disabled(!canPrint)
        .accessibilityIdentifier("sale-detail-reprint-button")
    }

    // MARK: - Full Void Section (`d18_detail_penjualan/code.html:148-170`)

    private func fullVoidSection(_ sale: Sale) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "xmark.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LumaTheme.error)
                    .frame(width: 40, height: 40)
                    .background(
                        LumaTheme.errorContainer,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Pembatalan penuh")
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text("Pilih atau tulis alasan wajib sebelum membatalkan transaksi.")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            GlacierFlowLayout(spacing: 8) {
                ForEach(Array(SaleDetailModel.presetVoidReasons.enumerated()), id: \.offset) { index, reason in
                    let isSelected = model.trimmedVoidReason == reason
                    Button {
                        reasonFieldFocused = false
                        model.selectPresetReason(reason)
                    } label: {
                        Text(reason)
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(
                                isSelected ? LumaTheme.onPrimaryContainer : LumaTheme.navyInk
                            )
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(
                                isSelected ? LumaTheme.primaryContainer : LumaTheme.background,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected ? LumaTheme.primary.opacity(0.25) : LumaTheme.outlineVariant,
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("void-reason-chip-\(index)")
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }

            TextField("Atau tulis alasan pembatalan…", text: $model.voidReason, axis: .vertical)
                .focused($reasonFieldFocused)
                .lineLimit(2...4)
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.navyInk)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glacierCard(
                    background: LumaTheme.surfaceVariant,
                    borderColor: reasonFieldFocused ? LumaTheme.glacierActive : LumaTheme.outline,
                    lineWidth: reasonFieldFocused ? 1.5 : 1,
                    radius: LumaTheme.radiusMD
                )
                .accessibilityIdentifier("void-reason-field")

            if let voidError = model.voidErrorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(LumaTheme.error)
                        .accessibilityHidden(true)
                    Text(voidError)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onErrorContainer)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glacierCard(
                    background: LumaTheme.errorContainer,
                    borderColor: LumaTheme.error.opacity(0.25),
                    radius: LumaTheme.radiusMD
                )
                .accessibilityIdentifier("sale-detail-void-error")
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(LumaTheme.warning)
                    .accessibilityHidden(true)

                Text(model.voidWarningGuidanceText)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onWarningContainer)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LumaTheme.warningContainer,
                in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
            )
            .accessibilityIdentifier("sale-detail-void-warning")
        }
        .padding(16)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
    }

    // MARK: - Sticky Destructive Footer (`d18_detail_penjualan/code.html:175-179`)

    private var voidFooter: some View {
        Button {
            reasonFieldFocused = false
            showVoidConfirm = true
        } label: {
            Text("Batalkan transaksi ini")
        }
        .buttonStyle(
            GlacierPrimaryPillButtonStyle(
                backgroundColor: LumaTheme.error,
                foregroundColor: LumaTheme.onError,
                minHeight: 52
            )
        )
        .disabled(!model.canConfirmVoid)
        .accessibilityIdentifier("sale-detail-void-open")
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

    // MARK: - Fallback

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .accessibilityHidden(true)

            Text(model.errorMessage ?? "Penjualan tidak ditemukan.")
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.navyInk)
                .multilineTextAlignment(.center)

            Button(action: onDone) {
                Text("Tutup")
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
            .accessibilityIdentifier("sale-detail-unavailable-close")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Explicit Void Confirmation Sheet (`SAL-06`)

/// Explicit confirmation step required by PRD `SAL-06`: shows the exact
/// transaction reference, amount, stock being returned, chosen reason, and
/// outside-app money notice before executing `model.confirmVoid()`.
private struct VoidConfirmationView: View {
    @ObservedObject var model: SaleDetailModel
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                confirmHeader

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let sale = model.sale {
                            VStack(alignment: .leading, spacing: 10) {
                                summaryRow("Transaksi", sale.reference)
                                summaryRow("Total", MoneyDisplay.rupiah(sale.total))
                                summaryRow("Alasan", model.trimmedVoidReason)
                                summaryRow("Stok kembali", model.stockReturnSummary)
                            }
                            .padding(16)
                            .glacierCard(radius: LumaTheme.radiusXL)

                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "info.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(LumaTheme.warning)
                                    .accessibilityHidden(true)
                                Text(model.voidWarningGuidanceText)
                                    .font(LumaTheme.labelSM)
                                    .foregroundStyle(LumaTheme.onWarningContainer)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glacierCard(
                                background: LumaTheme.warningContainer,
                                borderColor: LumaTheme.warning.opacity(0.25),
                                radius: LumaTheme.radiusLG
                            )
                        }

                        if let message = model.voidErrorMessage {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(LumaTheme.error)
                                    .accessibilityHidden(true)
                                Text(message)
                                    .font(LumaTheme.labelSM)
                                    .foregroundStyle(LumaTheme.onErrorContainer)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glacierCard(
                                background: LumaTheme.errorContainer,
                                borderColor: LumaTheme.error.opacity(0.25),
                                radius: LumaTheme.radiusLG
                            )
                        }
                    }
                    .padding(LumaTheme.gutterMD)
                }
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .interactiveDismissDisabled(model.isVoiding)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                confirmFooter
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var confirmHeader: some View {
        HStack(spacing: 8) {
            Button {
                onCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(LumaTheme.navyInk)
                    .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                    .background(LumaTheme.background, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.isVoiding)
            .accessibilityLabel("Tidak, kembali")
            .accessibilityIdentifier("cancel-void-button")

            Spacer()

            Text("Batalkan transaksi?")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            Spacer()
                .frame(width: LumaTheme.minimumHitTarget)
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.vertical, 12)
        .background(LumaTheme.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
        }
    }

    private func summaryRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Spacer(minLength: 8)
            Text(value)
                .font(LumaTheme.labelMD.monospacedDigit())
                .foregroundStyle(LumaTheme.navyInk)
                .multilineTextAlignment(.trailing)
        }
    }

    private var confirmFooter: some View {
        VStack(spacing: 8) {
            Button {
                Task {
                    if await model.confirmVoid() {
                        dismiss()
                        onCancel()
                    }
                }
            } label: {
                if model.isVoiding {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(LumaTheme.onError)
                        Text("Membatalkan…")
                    }
                } else {
                    Text("Ya, batalkan transaksi")
                }
            }
            .buttonStyle(
                GlacierPrimaryPillButtonStyle(
                    backgroundColor: LumaTheme.error,
                    foregroundColor: LumaTheme.onError,
                    minHeight: 50
                )
            )
            .disabled(!model.canConfirmVoid)
            .accessibilityIdentifier("confirm-void-button")

            Button(action: onCancel) {
                Text("Tidak")
            }
            .buttonStyle(GlacierSecondaryPillButtonStyle(minHeight: 46))
            .disabled(model.isVoiding)
            .accessibilityIdentifier("cancel-void-secondary-button")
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
}
