import SwiftUI
import LumaDomain
import LumaStore

/// D17 Struk (Glacier Blue, `d17_struk`): saved transaction banner, real printer
/// status with print/reprint action (no manual demo status toggle), clean white
/// `ReceiptDocument` without cash-change rows, and sticky `Selesai` footer.
///
/// Toolbar `receipt-close` stays unique and distinct from `cart-close` on D14,
/// so closing D17 and then D14 returns deterministically to Penjualan.
struct ReceiptView: View {
    @StateObject private var model: ReceiptModel
    @EnvironmentObject private var printerManager: PrinterManager
    @State private var didResetPrintOutcome = false

    private let onDone: () -> Void

    init(model: ReceiptModel, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            Group {
                if let sale = model.sale {
                    receipt(sale)
                } else if model.isLoading {
                    ProgressView("Memuat struk…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    unavailable
                }
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .navigationTitle("Struk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onDone) {
                        Label("Tutup struk", systemImage: "xmark")
                    }
                    .accessibilityIdentifier("receipt-close")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if model.sale != nil {
                    doneFooter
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

    // MARK: - Receipt

    private func receipt(_ sale: Sale) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusBanner(sale)
                printStatusCard(sale)
                ReceiptDocument(sale: sale)
            }
            .padding(LumaTheme.gutterMD)
        }
    }

    // MARK: - Saved / Voided Banner

    private func statusBanner(_ sale: Sale) -> some View {
        let isVoided = sale.isVoided
        let foreground = isVoided ? LumaTheme.onErrorContainer : LumaTheme.onSuccessContainer
        return HStack(spacing: 10) {
            Image(systemName: isVoided ? "xmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(isVoided ? LumaTheme.error : LumaTheme.success)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.statusBannerTitle)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(foreground)
                Text("\(sale.reference) · \(ProductFormat.hourMinute(sale.occurredAt))")
                    .font(LumaTheme.labelSM.monospacedDigit())
                    .foregroundStyle(foreground)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: isVoided ? LumaTheme.errorContainer : LumaTheme.successContainer,
            borderColor: (isVoided ? LumaTheme.error : LumaTheme.success).opacity(0.25),
            radius: LumaTheme.radiusLG
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("receipt-saved-banner")
    }

    // MARK: - Real Printer Status & Print / Reprint Action

    @ViewBuilder
    private func printStatusCard(_ sale: Sale) -> some View {
        if case .failed(let message, let shouldCheckPaper) = printerManager.lastPrintOutcome {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(LumaTheme.warning)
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

                printActionButton(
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
                radius: LumaTheme.radiusLG
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("receipt-print-status")
        } else {
            HStack(spacing: 12) {
                Image(systemName: leadingPrintSymbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(leadingPrintSymbolColor)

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

                printActionButton(
                    sale: sale,
                    title: printActionTitle,
                    prominentOnWarning: false
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glacierCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("receipt-print-status")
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
            return "\(printerManager.settingsRowDetail). Struk tetap tersimpan dan bisa dicetak ulang nanti."
        }
    }

    private var printActionTitle: String {
        switch printerManager.lastPrintOutcome {
        case .confirmed, .sentUnconfirmed:
            return "Cetak ulang"
        case .failed:
            return "Coba cetak lagi"
        case nil:
            return "Cetak struk"
        }
    }

    private func printActionButton(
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
        .accessibilityIdentifier("receipt-print-button")
    }

    // MARK: - Footer & Fallback

    private var doneFooter: some View {
        Button(action: onDone) {
            Text("Selesai")
        }
        .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: 52))
        .accessibilityIdentifier("receipt-done")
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

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Text(model.errorMessage ?? "Struk tidak ditemukan.")
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.navyInk)
                .multilineTextAlignment(.center)
            Button(action: onDone) {
                Text("Tutup")
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
            .accessibilityIdentifier("receipt-unavailable-close")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
