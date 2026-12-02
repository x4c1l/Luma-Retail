import SwiftUI
import LumaDomain
import LumaStore

/// D17 Struk: a saved sale rendered from its snapshots only.
///
/// The body is `ReceiptDocument`, shared with D18, so a void shows the same
/// **Batal** marker in both places. Printing is not wired yet; the button is
/// present but disabled and says so. Closing hands control back to the caller:
/// from D16 it ends the sale, from D20 it returns to the list. There is no
/// next-sale shortcut.
struct ReceiptView: View {
    @StateObject private var model: ReceiptModel
    @EnvironmentObject private var printerManager: PrinterManager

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
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Struk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup", action: onDone)
                        .accessibilityIdentifier("receipt-close")
                }
            }
        }
        .task { await model.load() }
    }

    // MARK: - Receipt

    private func receipt(_ sale: Sale) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ReceiptDocument(sale: sale)

                actions(sale)
            }
            .padding(16)
        }
    }

    // MARK: - Actions

    private func actions(_ sale: Sale) -> some View {
        VStack(spacing: 12) {
            Button {
                Task { await printerManager.printReceipt(for: sale) }
            } label: {
                if printerManager.isPrinting {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
                } else {
                    Label(
                        printButtonTitle,
                        systemImage: "printer"
                    )
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
                }
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .disabled(!printerManager.isReady || printerManager.isPrinting)
            .accessibilityIdentifier("receipt-print-button")

            if let outcome = printerManager.lastPrintOutcome {
                printOutcomeView(outcome)
            } else if !printerManager.isReady {
                Text("Printer belum tersambung (\(printerManager.settingsRowDetail)). Struk tetap tersimpan dan bisa dicetak ulang nanti.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    .multilineTextAlignment(.center)
            }

            Button(action: onDone) {
                Text("Selesai")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
        }
        .padding(.top, 8)
    }

    private var printButtonTitle: String {
        if case .failed = printerManager.lastPrintOutcome {
            return "Coba cetak lagi"
        }
        return "Cetak struk"
    }

    @ViewBuilder
    private func printOutcomeView(_ outcome: PrintJobOutcome) -> some View {
        switch outcome {
        case .confirmed(_, let message):
            Label(message, systemImage: "checkmark.circle")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.forest)
                .multilineTextAlignment(.center)
        case .sentUnconfirmed(_, let message):
            Label(message, systemImage: "paperplane.circle")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.forest)
                .multilineTextAlignment(.center)
        case .failed(let message, let shouldCheckPaper):
            VStack(spacing: 4) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .multilineTextAlignment(.center)
                if shouldCheckPaper {
                    Text("Periksa kertas dan daya printer sebelum mencoba ulang. Penjualan tetap tersimpan.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.7))
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
            Text(model.errorMessage ?? "Struk tidak ditemukan.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink)
                .multilineTextAlignment(.center)
            Button("Tutup", action: onDone)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
