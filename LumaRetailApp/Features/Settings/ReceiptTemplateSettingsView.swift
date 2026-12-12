import SwiftUI
import LumaDomain
import LumaStore

/// D19 Pengaturan · Template struk (`d19_atur_header_pratinjau_struk/code.html`
/// Glacier Blue):
/// - Circular back header with the Stitch `Tampilan Struk 58 mm` title and an
///   in-header `Selesai` pill while a field is focused.
/// - White header/footer form card with outlined multiline fields.
/// - Live 58 mm thermal paper preview (monospaced, dashed rules) with the
///   saved header/footer and a synthetic receipt that never contains a cash
///   received or change row (Patra product decision seq 12508 point 3).
/// - Real `PrinterManager` test print plus sticky `Simpan tampilan struk` CTA.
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
        VStack(spacing: 0) {
            SettingsScreenHeader(
                title: "Tampilan Struk 58 mm",
                backAccessibilityLabel: "Kembali ke Pengaturan",
                onBack: {
                    focusedField = nil
                    model.discardChanges()
                    dismiss()
                }
            ) {
                if focusedField != nil {
                    GlacierKeyboardDoneButton(accessibilityIdentifier: "settings-receipt-keyboard-done") {
                        focusedField = nil
                    }
                }
            }

            Group {
                if model.isLoaded {
                    editor
                } else if model.isLoading || !model.hasFinishedLoad {
                    ProgressView("Memuat template…")
                        .tint(LumaTheme.primary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    unavailable
                }
            }
        }
        .background(LumaTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.load() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.isLoaded && focusedField == nil {
                saveFooter
            }
        }
    }

    // MARK: - Editor

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                fieldsCard

                previewSection

                Text("Perubahan template hanya berlaku untuk transaksi berikutnya. Struk lama tetap tampil sesuai snapshot transaksi.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)

                testPrintSection

                if let confirmation = model.confirmationMessage {
                    Label(confirmation, systemImage: "checkmark.circle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.success)
                        .accessibilityIdentifier("settings-receipt-confirmation")
                }

                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.warning)
                        .accessibilityIdentifier("settings-receipt-error")
                }

                secondaryActions
            }
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, LumaTheme.gutterMD)
            .padding(.bottom, LumaTheme.gutterMD)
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
        .glacierCard()
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterSM) {
            Text("Pratinjau kertas 58 mm")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)

            Receipt58mmPreview(
                shopName: model.shopName,
                headerText: model.trimmedHeader,
                footerText: model.trimmedFooter,
                sample: model.sampleReceipt
            )
            .frame(maxWidth: .infinity)
        }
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
                        .tint(LumaTheme.primary)
                } else {
                    Label("Tes cetak 58 mm", systemImage: "printer")
                }
            }
            .buttonStyle(GlacierSecondaryPillButtonStyle())
            .disabled(!printerManager.isReady || printerManager.isPrinting)
            .accessibilityIdentifier("settings-receipt-test-print")

            if !printerManager.isReady {
                Text("Sambungkan printer 58 mm di Pengaturan > Printer untuk tes cetak.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }

            if let outcome = printerManager.lastPrintOutcome {
                switch outcome {
                case .confirmed(_, let message):
                    Label(message, systemImage: "checkmark.circle")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.success)
                case .sentUnconfirmed(_, let message):
                    Label(message, systemImage: "paperplane.circle")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.primary)
                case .failed(let message, _):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.warning)
                }
            }
        }
    }

    private var secondaryActions: some View {
        HStack(spacing: 12) {
            Button {
                focusedField = nil
                model.resetToDefault()
            } label: {
                Text("Reset ke bawaan")
            }
            .buttonStyle(GlacierSecondaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
            .disabled(model.isSaving || model.isDefault)
            .accessibilityIdentifier("settings-receipt-reset")

            Button {
                focusedField = nil
                model.discardChanges()
                dismiss()
            } label: {
                Text("Batal")
            }
            .buttonStyle(GlacierSecondaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
            .disabled(model.isSaving)
            .accessibilityIdentifier("settings-receipt-cancel")
        }
    }

    private var saveFooter: some View {
        VStack(spacing: 0) {
            Divider()
                .overlay(LumaTheme.outlineVariant)
            Button {
                focusedField = nil
                Task { _ = await model.save() }
            } label: {
                if model.isSaving {
                    ProgressView()
                        .tint(LumaTheme.onPrimary)
                } else {
                    Text(model.errorMessage == nil
                        ? "Simpan tampilan struk"
                        : "Coba simpan lagi")
                }
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            .disabled(model.isSaving || !model.hasChanges)
            .accessibilityIdentifier("settings-receipt-save")
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 12)
            .padding(.bottom, 8)
        }
        .background(LumaTheme.surface)
    }

    // MARK: - Unavailable

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 36))
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Text(model.errorMessage ?? "Profil toko belum ada di perangkat ini.")
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .multilineTextAlignment(.center)
            Button("Coba lagi") {
                Task { await model.load() }
            }
            .buttonStyle(GlacierSecondaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func field<Content: View>(
        label: String,
        note: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)
            content()
                .font(LumaTheme.bodyLG)
                .foregroundStyle(LumaTheme.navyInk)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(
                    LumaTheme.surface,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                        .stroke(LumaTheme.outline, lineWidth: 1)
                )
            Text(note)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
        }
    }
}

// MARK: - 58 mm Thermal Paper Preview

/// Realistic 58 mm thermal receipt preview (~280 pt paper width) where long
/// header, item, and footer lines wrap cleanly while amounts stay aligned and
/// readable on a single line. It carries no cash received or change row.
private struct Receipt58mmPreview: View {
    let shopName: String
    let headerText: String?
    let footerText: String?
    let sample: ReceiptTemplateSettingsModel.SampleReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 3) {
                Text(shopName)
                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                    .foregroundStyle(LumaTheme.navyInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if let headerText {
                    Text(headerText)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("receipt-preview-header")
                }

                Text("\(sample.reference) · \(sample.dateText)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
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
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(LumaTheme.navyInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(0)
                            Spacer(minLength: 4)
                            Text(MoneyDisplay.rupiah(line.lineTotal))
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                .foregroundStyle(LumaTheme.navyInk)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .layoutPriority(1)
                        }
                        Text(line.quantityAndPrice)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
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
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("receipt-preview-footer")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .frame(maxWidth: 280)
        .background(
            LumaTheme.surface,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                .stroke(LumaTheme.outlineVariant, lineWidth: 1)
        )
        .shadow(color: LumaTheme.navyInk.opacity(0.05), radius: 6, y: 2)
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
                        LumaTheme.outline,
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
                }
            )
    }

    private func summaryRow(_ label: String, value: String, emphasized: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(emphasized ? .caption : .caption2, design: .monospaced)
                    .weight(emphasized ? .bold : .regular))
                .foregroundStyle(emphasized ? LumaTheme.navyInk : LumaTheme.onSurfaceVariant)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(emphasized ? .caption : .caption2, design: .monospaced)
                    .weight(emphasized ? .bold : .regular))
                .foregroundStyle(LumaTheme.navyInk)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}
