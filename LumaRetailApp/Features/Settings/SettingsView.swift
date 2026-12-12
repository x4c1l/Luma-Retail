import SwiftUI
import LumaDomain
import LumaStore

/// D22 Pengaturan (`d22_pengaturan/code.html` Glacier Blue):
/// - Ice-blue canvas with a plain `Pengaturan` headline plus the store name
///   and offline subtitle from Stitch.
/// - Grouped white cards for Toko (Profil toko, Penjualan & PPN), Struk &
///   Printer (Template struk, Printer Bluetooth 58 mm), Data (Cadangkan &
///   pulihkan), and Tentang, each row carrying its real current value.
/// - No optional D26 Tutup Hari route (out of Batch 4 scope).
struct SettingsView: View {
    let storeName: String
    @ObservedObject var shopSettings: ShopSettingsModel
    @ObservedObject var shopProfile: ShopProfileSettingsModel
    @ObservedObject var receiptTemplate: ReceiptTemplateSettingsModel
    @ObservedObject var printerManager: PrinterManager
    @ObservedObject var backupRestore: BackupRestoreModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: LumaTheme.gutterLG) {
                    header

                    SettingsGroupCard(title: "Toko") {
                        NavigationLink {
                            ShopProfileSettingsView(model: shopProfile)
                        } label: {
                            SettingsRow(
                                iconName: "storefront",
                                title: "Profil toko",
                                detail: storeName
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-row-profile")

                        rowDivider

                        NavigationLink {
                            SalesSettingsView(model: shopSettings, receiptTemplate: receiptTemplate)
                        } label: {
                            SettingsRow(
                                iconName: "percent",
                                title: "Penjualan & PPN",
                                detail: ppnDetail
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-row-sales")
                    }

                    SettingsGroupCard(title: "Struk & Printer") {
                        NavigationLink {
                            ReceiptTemplateSettingsView(model: receiptTemplate)
                        } label: {
                            SettingsRow(
                                iconName: "doc.text",
                                title: "Template struk",
                                detail: "Header, footer, pratinjau 58 mm · \(receiptTemplate.statusSummary)"
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-row-receipt-template")

                        rowDivider

                        NavigationLink {
                            PrinterSettingsView(
                                model: printerManager,
                                shopName: storeName,
                                headerText: receiptTemplate.trimmedHeader,
                                footerText: receiptTemplate.trimmedFooter,
                                sample: receiptTemplate.sampleReceipt
                            )
                        } label: {
                            SettingsRow(
                                iconName: "printer",
                                title: "Printer Bluetooth 58 mm",
                                detail: printerManager.settingsRowDetail,
                                iconBackground: printerManager.isReady
                                    ? LumaTheme.successContainer
                                    : LumaTheme.background,
                                iconColor: printerManager.isReady
                                    ? LumaTheme.success
                                    : LumaTheme.primary,
                                detailColor: printerManager.isReady
                                    ? LumaTheme.success
                                    : LumaTheme.onSurfaceVariant
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-row-printer")
                    }

                    SettingsGroupCard(title: "Data") {
                        NavigationLink {
                            BackupSettingsView(model: backupRestore)
                        } label: {
                            SettingsRow(
                                iconName: "arrow.up.arrow.down",
                                title: "Cadangkan & pulihkan",
                                detail: backupRestore.rowDetail,
                                iconBackground: LumaTheme.primaryContainer,
                                iconColor: LumaTheme.primary
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-row-backup")
                    }

                    SettingsGroupCard(title: "Tentang") {
                        NavigationLink {
                            AboutSettingsView()
                        } label: {
                            SettingsRow(
                                iconName: "info.circle",
                                title: "Tentang Luma Retail",
                                detail: "Versi \(AboutSettingsView.versionText)"
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-row-about")
                    }
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, 8)
                .padding(.bottom, LumaTheme.gutterLG)
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await shopSettings.load()
                await receiptTemplate.load()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Pengaturan")
                .lumaHeadlineLG()
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)
            Text("\(storeName) · Offline di iPhone ini")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(LumaTheme.outlineVariant)
            .frame(height: 1)
            .padding(.leading, 68)
    }

    /// Honest PPN summary for the Toko card (SET-01).
    private var ppnDetail: String {
        guard shopSettings.isLoaded else { return "Rupiah (IDR)" }
        if !shopSettings.ppnEnabled { return "Rupiah (IDR) · PPN nonaktif" }
        return shopSettings.rateText.isEmpty
            ? "Rupiah (IDR) · PPN aktif"
            : "Rupiah (IDR) · PPN \(shopSettings.rateText)%"
    }
}

// MARK: - Shared Glacier Blue settings chrome

/// White grouped card with the Stitch `label-sm` section caption above it.
struct SettingsGroupCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: LumaTheme.gutterSM) {
            Text(title)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LumaTheme.surface,
                in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
                    .stroke(LumaTheme.outlineVariant, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous))
        }
    }
}

/// Stitch settings row: 40 pt tonal icon tile, title, honest value, chevron.
struct SettingsRow: View {
    let iconName: String
    let title: String
    let detail: String?
    var iconBackground: Color = LumaTheme.background
    var iconColor: Color = LumaTheme.primary
    var detailColor: Color = LumaTheme.onSurfaceVariant

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 40, height: 40)
                .background(
                    iconBackground,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                if let detail {
                    Text(detail)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(detailColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LumaTheme.onSurfaceVariant)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Shared sub-screen header: circular back button, headline, optional right
/// accessory (keyboard `Selesai` pill). Keeps Stitch D02/D03/D19/D23 chrome.
struct SettingsScreenHeader<Accessory: View>: View {
    let title: String
    let backAccessibilityLabel: String
    let onBack: () -> Void
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 8) {
            GlacierCircleBackButton(accessibilityLabel: backAccessibilityLabel, action: onBack)

            Spacer(minLength: 4)

            Text(title)
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 4)

            accessory
                .frame(minWidth: LumaTheme.minimumHitTarget, alignment: .trailing)
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

extension SettingsScreenHeader where Accessory == EmptyView {
    init(title: String, backAccessibilityLabel: String, onBack: @escaping () -> Void) {
        self.init(
            title: title,
            backAccessibilityLabel: backAccessibilityLabel,
            onBack: onBack,
            accessory: { EmptyView() }
        )
    }
}

/// D22 · Toko: edit the store name and the optional phone number.
///
/// The same field rules as onboarding apply, the phone stays on the device,
/// and a saved name reaches Beranda through the session. Leaving without
/// Simpan discards the edits, like the PPN screen.
struct ShopProfileSettingsView: View {
    @ObservedObject var model: ShopProfileSettingsModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @FocusState private var phoneFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SettingsScreenHeader(
                title: "Profil toko",
                backAccessibilityLabel: "Kembali ke Pengaturan",
                onBack: {
                    nameFocused = false
                    phoneFocused = false
                    dismiss()
                }
            ) {
                if nameFocused || phoneFocused {
                    GlacierKeyboardDoneButton(accessibilityIdentifier: "settings-shop-keyboard-done") {
                        nameFocused = false
                        phoneFocused = false
                    }
                }
            }

            Group {
                if model.isLoaded {
                    editor
                } else if model.isLoading || !model.hasFinishedLoad {
                    ProgressView("Memuat profil…")
                        .tint(LumaTheme.primary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    unavailable
                }
            }
        }
        .background(LumaTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await model.load()
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                VStack(alignment: .leading, spacing: 20) {
                    field(
                        label: "Nama toko",
                        note: "Wajib. Muncul di Beranda dan struk."
                    ) {
                        TextField("Contoh: Warung Bu Sari", text: $model.nameText)
                            .focused($nameFocused)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.next)
                            .onSubmit { phoneFocused = true }
                            .accessibilityIdentifier("settings-shop-name")
                    }

                    field(
                        label: "Nomor telepon (opsional)",
                        note: "Hanya disimpan di perangkat ini kecuali Anda menyetujui pengiriman terpisah."
                    ) {
                        TextField("Contoh: 0812-3456-7890", text: $model.phoneText)
                            .focused($phoneFocused)
                            .keyboardType(.phonePad)
                            .submitLabel(.done)
                            .accessibilityIdentifier("settings-shop-phone")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(
                            "Kirim nomor telepon toko (opsional)",
                            isOn: $model.phoneConsent
                        )
                        .font(LumaTheme.labelLG)
                        .tint(LumaTheme.primary)
                        .accessibilityIdentifier("settings-shop-phone-consent")

                        Text(PhoneRegistrationConsentMetadata.approvedPurposeSummary)
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)

                        if model.phoneConsent && model.phoneText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Isi nomor telepon di atas untuk mengirim, atau matikan agar tetap lokal.")
                                .font(LumaTheme.helper)
                                .foregroundStyle(LumaTheme.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text(model.phoneConsentStatusText)
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings-shop-phone-status")
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LumaTheme.background,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                            .stroke(LumaTheme.outlineVariant, lineWidth: 1)
                    )
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glacierCard()

                Text("Perubahan nama berlaku untuk Beranda dan struk berikutnya. Penjualan dan struk yang sudah tersimpan tidak berubah.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)

                if let confirmation = model.confirmationMessage {
                    Label(confirmation, systemImage: "checkmark.circle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.success)
                }

                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.warning)
                }

                Button {
                    nameFocused = false
                    phoneFocused = false
                    Task { _ = await model.save() }
                } label: {
                    if model.isSaving {
                        ProgressView()
                            .tint(LumaTheme.onPrimary)
                    } else {
                        Text("Simpan profil")
                    }
                }
                .buttonStyle(GlacierPrimaryPillButtonStyle())
                .disabled(model.isSaving || !model.hasChanges || !model.isNameFilled)
                .accessibilityIdentifier("settings-shop-save")
            }
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.vertical, LumaTheme.gutterMD)
        }
    }

    /// Shown when the shop profile cannot be read, so the owner never edits
    /// fields that have nothing behind them.
    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "storefront")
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

/// D22 · Penjualan & PPN: PPN toggle, rate field, and route to D19 Template
/// struk.
///
/// Editing here can only affect the next sale. Committed sales keep their
/// stored rate and amount, so a saved receipt never changes.
struct SalesSettingsView: View {
    @ObservedObject var model: ShopSettingsModel
    @ObservedObject var receiptTemplate: ReceiptTemplateSettingsModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var rateFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SettingsScreenHeader(
                title: "Penjualan & PPN",
                backAccessibilityLabel: "Kembali ke Pengaturan",
                onBack: {
                    rateFocused = false
                    dismiss()
                }
            ) {
                if rateFocused {
                    GlacierKeyboardDoneButton(accessibilityIdentifier: "settings-ppn-keyboard-done") {
                        rateFocused = false
                    }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Tambahkan PPN", isOn: $model.ppnEnabled)
                            .font(LumaTheme.labelLG)
                            .tint(LumaTheme.primary)
                            .disabled(model.isSaving)
                            .accessibilityIdentifier("settings-ppn-toggle")

                        if model.ppnEnabled {
                            Text("Tarif PPN (%)")
                                .font(LumaTheme.labelMD)
                                .foregroundStyle(LumaTheme.navyInk)
                            TextField("Contoh: 11 atau 11,5", text: $model.rateText)
                                .font(LumaTheme.bodyLG)
                                .foregroundStyle(LumaTheme.navyInk)
                                .keyboardType(.decimalPad)
                                .submitLabel(.done)
                                .focused($rateFocused)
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
                                .accessibilityIdentifier("settings-ppn-rate")
                            if !model.isRateValid {
                                Text("Masukkan tarif antara 0 dan 100, maksimal dua angka desimal.")
                                    .font(LumaTheme.helper)
                                    .foregroundStyle(LumaTheme.warning)
                            }
                            Text("PPN dihitung dari subtotal setelah diskon.")
                                .font(LumaTheme.labelSM)
                                .foregroundStyle(LumaTheme.onSurfaceVariant)
                        } else {
                            Text("PPN mati. Penjualan dicatat tanpa pajak tambahan.")
                                .font(LumaTheme.labelSM)
                                .foregroundStyle(LumaTheme.onSurfaceVariant)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glacierCard()

                    Text("Setelan ini berlaku untuk penjualan berikutnya. Penjualan dan struk yang sudah tersimpan tidak berubah.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)

                    NavigationLink {
                        ReceiptTemplateSettingsView(model: receiptTemplate)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(LumaTheme.primary)
                                .frame(width: 40, height: 40)
                                .background(
                                    LumaTheme.background,
                                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Template struk")
                                    .font(LumaTheme.titleMD)
                                    .foregroundStyle(LumaTheme.navyInk)
                                Text("Header, footer, dan pratinjau 58 mm · \(receiptTemplate.statusSummary)")
                                    .font(LumaTheme.labelSM)
                                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(LumaTheme.onSurfaceVariant)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glacierCard()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-receipt-template-link")

                    if let confirmation = model.confirmationMessage {
                        Label(confirmation, systemImage: "checkmark.circle")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.success)
                    }

                    if let errorMessage = model.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.warning)
                    }

                    Button {
                        rateFocused = false
                        Task { _ = await model.save() }
                    } label: {
                        if model.isSaving {
                            ProgressView()
                                .tint(LumaTheme.onPrimary)
                        } else {
                            Text("Simpan setelan")
                        }
                    }
                    .buttonStyle(GlacierPrimaryPillButtonStyle())
                    .disabled(model.isSaving || !model.hasChanges || !model.isRateValid)
                    .accessibilityIdentifier("settings-ppn-save")
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.vertical, LumaTheme.gutterMD)
            }
        }
        .background(LumaTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await model.load()
            await receiptTemplate.load()
        }
    }
}

/// The screen for a settings group whose feature arrives in a later story.
/// It states the real availability (SET-01) instead of wiring a dead action.
struct SettingsStateView: View {
    let title: String
    let iconName: String
    let message: String
    let detail: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 36))
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Text(message)
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LumaTheme.background.ignoresSafeArea())
    }
}

/// D22 · Tentang: the installed build and where the data lives.
struct AboutSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SettingsScreenHeader(
                title: "Tentang",
                backAccessibilityLabel: "Kembali ke Pengaturan",
                onBack: { dismiss() }
            )

            ScrollView {
                VStack(alignment: .leading, spacing: LumaTheme.gutterMD) {
                    VStack(alignment: .leading, spacing: 12) {
                        aboutRow(label: "Aplikasi", value: "Luma Retail")
                        Rectangle()
                            .fill(LumaTheme.outlineVariant)
                            .frame(height: 1)
                        aboutRow(label: "Versi", value: Self.versionText)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glacierCard()

                    Text("Data toko, produk, dan penjualan tersimpan lokal di perangkat ini.")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.vertical, LumaTheme.gutterMD)
            }
        }
        .background(LumaTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func aboutRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Text(value)
                .font(LumaTheme.bodyLG)
                .foregroundStyle(LumaTheme.navyInk)
        }
    }

    /// The installed version and build, or an honest placeholder when the
    /// bundle carries none (for example under the screenshot harness).
    static var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (version, build) {
        case let (v?, b?): return "\(v) (\(b))"
        case let (v?, nil): return v
        case let (nil, b?): return b
        default: return "belum tersedia"
        }
    }
}
