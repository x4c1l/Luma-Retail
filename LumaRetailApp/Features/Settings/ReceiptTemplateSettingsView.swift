import SwiftUI
import LumaDomain
import LumaStore

/// D19 Pengaturan · Template struk: multiline header/footer editor with a
/// realistic 58 mm thermal paper preview.
struct ReceiptTemplateSettingsView: View {
    @ObservedObject var model: ReceiptTemplateSettingsModel
    @EnvironmentObject private var printerManager: PrinterManager
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?

    private enum Field {
        case header
        case footer
    }

    var body: some View {
        Group {
            if model.isLoaded {
                editor
            } else if model.isLoading || !model.hasFinishedLoad {
                ProgressView("Memuat template…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                unavailable
            }
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle("Template struk")
        .task { await model.load() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Selesai") { focusedField = nil }
                    .tint(LumaTheme.forest)
            }
        }
    }

    // MARK: - Editor

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                previewSection

                fieldsCard

                Text("Perubahan template hanya berlaku untuk transaksi berikutnya. Struk lama tetap tampil sesuai snapshot transaksi.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))

                testPrintSection

                if let confirmation = model.confirmationMessage {
                    Label(confirmation, systemImage: "checkmark.circle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.forest)
                        .accessibilityIdentifier("settings-receipt-confirmation")
                }

                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                        .accessibilityIdentifier("settings-receipt-error")
                }

                actionButtons
            }
            .padding(16)
        }
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pratinjau 58 mm (contoh)")
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink.opacity(0.75))

            Receipt58mmPreview(
                shopName: model.shopName,
                headerText: model.trimmedHeader,
                footerText: model.trimmedFooter,
                sample: model.sampleReceipt
            )
            .frame(maxWidth: .infinity)
        }
    }

    private var fieldsCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            field(
                label: "Header struk (opsional)",
                note: "Muncul di bawah nama toko. Cocok untuk alamat atau jam buka."
            ) {
                TextField(
                    "Contoh: Jl. Merdeka No. 12\nBuka 06.00 - 21.00",
                    text: $model.headerText,
                    axis: .vertical
                )
                .lineLimit(3...6)
                .focused($focusedField, equals: .header)
                .accessibilityIdentifier("settings-receipt-header")
            }

            field(
                label: "Footer struk (opsional)",
                note: "Muncul di bagian bawah struk. Cocok untuk ucapan terima kasih atau catatan."
            ) {
                TextField(
                    "Contoh: Terima kasih sudah berbelanja\nBarang yang sudah dibeli tidak dapat ditukar",
                    text: $model.footerText,
                    axis: .vertical
                )
                .lineLimit(3...6)
                .focused($focusedField, equals: .footer)
                .accessibilityIdentifier("settings-receipt-footer")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                focusedField = nil
                Task { _ = await model.save() }
            } label: {
                if model.isSaving {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                } else {
                    Text(model.errorMessage == nil ? "Simpan template" : "Coba simpan lagi")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
            .disabled(model.isSaving || !model.hasChanges)
            .accessibilityIdentifier("settings-receipt-save")

            HStack(spacing: 12) {
                Button {
                    focusedField = nil
                    model.resetToDefault()
                } label: {
                    Text("Reset ke bawaan")
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .disabled(model.isSaving || model.isDefault)
                .accessibilityIdentifier("settings-receipt-reset")

                Button {
                    focusedField = nil
                    model.discardChanges()
                    dismiss()
                } label: {
                    Text("Batal")
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.ink)
                .disabled(model.isSaving)
                .accessibilityIdentifier("settings-receipt-cancel")
            }
        }
    }

    // MARK: - Unavailable

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 36))
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
            Text(model.errorMessage ?? "Profil toko belum ada di perangkat ini.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
                .multilineTextAlignment(.center)
            Button("Coba lagi") {
                Task { await model.load() }
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var testPrintSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                let doc = ReceiptPrintConverter.fromTemplateSample(
                    shopName: model.shopName,
                    headerText: model.trimmedHeader,
                    footerText: model.trimmedFooter,
                    sample: model.sampleReceipt
                )
                Task { await printerManager.printSample(doc) }
            } label: {
                if printerManager.isPrinting {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                } else {
                    Label("Tes cetak 58 mm", systemImage: "printer")
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .disabled(!printerManager.isReady || printerManager.isPrinting)
            .accessibilityIdentifier("settings-receipt-test-print")

            if !printerManager.isReady {
                Text("Sambungkan printer 58 mm di Pengaturan > Printer untuk tes cetak.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }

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
            }
        }
    }

    private func field<Content: View>(
        label: String,
        note: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
            content()
                .font(LumaTheme.body)
                .padding(12)
                .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))
            Text(note)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
        }
    }
}

// MARK: - 58 mm Thermal Paper Preview

/// Realistic 58 mm thermal receipt preview (~280 pt paper width) where long
/// header, item, and footer lines wrap cleanly while amounts stay aligned and
/// readable on a single line.
private struct Receipt58mmPreview: View {
    let shopName: String
    let headerText: String?
    let footerText: String?
    let sample: ReceiptTemplateSettingsModel.SampleReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 4) {
                Text(shopName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(LumaTheme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if let headerText {
                    Text(headerText)
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("receipt-preview-header")
                }

                Text("\(sample.reference) · \(sample.dateText)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)

            dashedDivider

            VStack(alignment: .leading, spacing: 8) {
                ForEach(sample.lines) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .top, spacing: 8) {
                            Text(line.name)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(LumaTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(0)
                            Spacer(minLength: 4)
                            Text(MoneyDisplay.rupiah(line.lineTotal))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(LumaTheme.ink)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .layoutPriority(1)
                        }
                        Text(line.quantityAndPrice)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(LumaTheme.ink.opacity(0.65))
                    }
                }
            }

            dashedDivider

            VStack(spacing: 4) {
                summaryRow("Subtotal", value: MoneyDisplay.rupiah(sample.subtotal))
                summaryRow("Diskon", value: "-\(MoneyDisplay.rupiah(sample.discount))")
                if sample.ppnRateBasisPoints > 0 {
                    summaryRow(
                        "PPN (\(PercentText.text(basisPoints: sample.ppnRateBasisPoints))%)",
                        value: MoneyDisplay.rupiah(sample.taxAmount)
                    )
                }
                summaryRow("Total", value: MoneyDisplay.rupiah(sample.total), emphasized: true)
                summaryRow("Bayar", value: sample.paymentMethod)
            }

            if let footerText {
                dashedDivider

                Text(footerText)
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("receipt-preview-footer")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .frame(maxWidth: 280)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(LumaTheme.ink.opacity(0.14))
        )
        .shadow(color: LumaTheme.ink.opacity(0.06), radius: 6, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("receipt-58mm-preview")
    }

    private var dashedDivider: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(height: 1)
            .overlay(
                GeometryReader { proxy in
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 0.5))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: 0.5))
                    }
                    .stroke(
                        LumaTheme.ink.opacity(0.25),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
                }
            )
    }

    private func summaryRow(_ label: String, value: String, emphasized: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(emphasized ? .caption.weight(.bold) : .caption2)
                .foregroundStyle(LumaTheme.ink.opacity(emphasized ? 1 : 0.7))
            Spacer(minLength: 4)
            Text(value)
                .font((emphasized ? Font.caption.weight(.bold) : Font.caption2).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}
