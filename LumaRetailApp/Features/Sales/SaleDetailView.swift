import SwiftUI
import LumaDomain
import LumaStore

/// D18 Detail penjualan: the payment and stock facts of one saved sale, the
/// stored receipt under them, and **Batalkan transaksi** in the secondary
/// actions.
///
/// The screen shows only what was stored at checkout. A void flips the status
/// and returns the stock; it never reprices anything. Money handed back to the
/// buyer happens outside the app, so the confirmation says so in plain words.
struct SaleDetailView: View {
    @StateObject private var model: SaleDetailModel
    @EnvironmentObject private var printerManager: PrinterManager
    let onDone: () -> Void

    @State private var showReceipt = false
    @State private var showVoidConfirm = false

    init(model: SaleDetailModel, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            Group {
                if let sale = model.sale {
                    detail(sale)
                } else if model.isLoading {
                    ProgressView("Memuat penjualan…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    unavailable
                }
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Detail penjualan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup", action: onDone)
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
        .task { await model.load() }
    }

    // MARK: - Body

    private func detail(_ sale: Sale) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                facts(sale)
                lines(sale)
                ReceiptDocument(sale: sale)
                actions(sale)
            }
            .padding(16)
        }
    }

    /// Payment and stock facts: what was paid, and what comes back on a void.
    private func facts(_ sale: Sale) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(sale.reference)
                .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
            Text(ProductFormat.date(sale.occurredAt))
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))

            Divider()

            factRow("Pembayaran", sale.payment.method?.displayName ?? "Tanpa pembayaran")
            factRow("Dibayar", MoneyDisplay.rupiah(sale.payment.amount))
            factRow("Total transaksi", MoneyDisplay.rupiah(sale.total))
            factRow("Stok kembali", stockReturnText(sale))

            if let record = sale.void {
                Divider()
                Label("Transaksi dibatalkan", systemImage: "xmark.circle")
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.amber)
                factRow("Waktu batal", ProductFormat.date(record.voidedAt))
                factRow("Alasan", record.reason)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
    }

    private func lines(_ sale: Sale) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Barang yang dibeli")
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)

            ForEach(sale.lines) { line in
                Text(
                    "\(line.displayQuantity.displayText) \(line.unitLabel) \(line.productName)"
                )
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Actions

    private func actions(_ sale: Sale) -> some View {
        VStack(spacing: 12) {
            Button { showReceipt = true } label: {
                Label("Lihat struk", systemImage: "doc.text")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)

            Button {
                Task { await printerManager.printReceipt(for: sale) }
            } label: {
                if printerManager.isPrinting {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
                } else {
                    Label("Cetak ulang struk", systemImage: "printer")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
                }
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .disabled(!printerManager.isReady || printerManager.isPrinting)
            .accessibilityIdentifier("sale-detail-reprint-button")

            if let outcome = printerManager.lastPrintOutcome {
                switch outcome {
                case .confirmed(_, let message):
                    Label(message, systemImage: "checkmark.circle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.forest)
                case .sentUnconfirmed(_, let message):
                    Label(message, systemImage: "paperplane.circle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.forest)
                case .failed(let message, _):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                }
            } else if !printerManager.isReady {
                Text("Sambungkan printer 58 mm di Pengaturan > Printer untuk cetak ulang.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    .multilineTextAlignment(.center)
            }

            if sale.status == .paid {
                Button(role: .destructive) {
                    model.voidReason = ""
                    showVoidConfirm = true
                } label: {
                    Label("Batalkan transaksi", systemImage: "xmark.circle")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget + 4)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.amber)
            } else {
                Text("Transaksi ini sudah dibatalkan. Struk dan nominal aslinya tetap tersimpan.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Helpers

    /// Plain-language stock summary: what the sale took out, per line.
    private func stockReturnText(_ sale: Sale) -> String {
        sale.lines
            .map { "\($0.displayQuantity.displayText) \($0.unitLabel) \($0.productName)" }
            .joined(separator: ", ")
    }

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
            Spacer(minLength: 8)
            Text(value)
                .font(LumaTheme.body.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
                .multilineTextAlignment(.trailing)
        }
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
            Text(model.errorMessage ?? "Penjualan tidak ditemukan.")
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

/// The confirmation before a void: what it cancels, what comes back, and why
/// money never moves inside the app.
///
/// The confirm button stays disabled until the reason survives trimming, so the
/// audit row can never be written without a reason.
private struct VoidConfirmationView: View {
    @ObservedObject var model: SaleDetailModel
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let sale = model.sale {
                    Section("Yang dibatalkan") {
                        Text("Transaksi \(sale.reference)")
                            .font(LumaTheme.body.weight(.semibold))
                        Text("Total \(MoneyDisplay.rupiah(sale.total))")
                            .font(LumaTheme.body)
                        Text("Stok kembali: \(stockText(sale))")
                            .font(LumaTheme.body)
                    }

                    Section("Uang pembeli") {
                        Text(cashNote(sale))
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    }
                }

                Section("Alasan pembatalan") {
                    TextField("Contoh: pembeli batal beli", text: $model.voidReason, axis: .vertical)
                        .lineLimit(2...4)
                        .accessibilityIdentifier("void-reason-field")
                    if let message = model.voidErrorMessage {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.amber)
                    }
                }
            }
            .navigationTitle("Batalkan transaksi?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tidak", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Batalkan") {
                        Task {
                            if await model.confirmVoid() {
                                dismiss()
                                onCancel()
                            }
                        }
                    }
                    .disabled(!model.canConfirmVoid)
                    .accessibilityIdentifier("confirm-void-button")
                }
            }
            .overlay {
                if model.isVoiding {
                    ProgressView("Membatalkan…")
                        .padding(24)
                        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                }
            }
        }
    }

    private func stockText(_ sale: Sale) -> String {
        sale.lines
            .map { "\($0.displayQuantity.displayText) \($0.unitLabel) \($0.productName)" }
            .joined(separator: ", ")
    }

    /// Cash leaves the drawer by the owner's hand; QRIS is settled by the
    /// provider. The app records the cancellation only.
    private func cashNote(_ sale: Sale) -> String {
        switch sale.payment.method {
        case .cash:
            return "Uang \(MoneyDisplay.rupiah(sale.payment.amount)) dikembalikan oleh pemilik di luar aplikasi. Aplikasi hanya mencatat pembatalan dan mengembalikan stok."
        case .qris:
            return "Transaksi QRIS sebesar \(MoneyDisplay.rupiah(sale.payment.amount)) diselesaikan di luar aplikasi. Aplikasi hanya mencatat pembatalan dan mengembalikan stok."
        case nil:
            return "Tidak ada uang yang berpindah. Aplikasi mencatat pembatalan dan mengembalikan stok."
        }
    }
}
