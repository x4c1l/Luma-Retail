import SwiftUI
import LumaDomain
import LumaStore

/// D22 Pengaturan with the grouped sections from the design brief: Toko,
/// Penjualan dan struk, Printer, Data, Tentang.
///
/// Toko edits the real shop profile and Penjualan dan struk holds the PPN
/// setting (LR-3.1). The receipt template (D19), printer (D23) and backup
/// (D24-D25) screens arrive in later stories, so those rows open a state
/// screen that says what is available instead of a dead action, and Tentang
/// shows the installed build.
struct SettingsView: View {
    let storeName: String
    @ObservedObject var shopSettings: ShopSettingsModel
    @ObservedObject var shopProfile: ShopProfileSettingsModel
    @ObservedObject var receiptTemplate: ReceiptTemplateSettingsModel
    @ObservedObject var printerManager: PrinterManager
    @ObservedObject var backupRestore: BackupRestoreModel

    private let groups = [
        "Toko",
        "Penjualan dan struk",
        "Printer",
        "Data",
        "Tentang"
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(groups, id: \.self) { group in
                        NavigationLink {
                            destination(for: group)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group)
                                    .font(LumaTheme.body)
                                if let detail = detail(for: group) {
                                    Text(detail)
                                        .font(LumaTheme.helper)
                                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Pengaturan")
            .task {
                await shopSettings.load()
                await receiptTemplate.load()
            }
        }
    }

    /// The current value shown under each group row.
    private func detail(for group: String) -> String? {
        switch group {
        case "Toko":
            return storeName
        case "Penjualan dan struk":
            guard shopSettings.isLoaded else { return nil }
            if !shopSettings.ppnEnabled { return "PPN mati" }
            return shopSettings.rateText.isEmpty ? "PPN aktif" : "PPN \(shopSettings.rateText)%"
        case "Printer":
            return printerManager.settingsRowDetail
        case "Data":
            return backupRestore.rowDetail
        case "Tentang":
            return "Versi \(AboutSettingsView.versionText)"
        default:
            return nil
        }
    }

    @ViewBuilder
    private func destination(for group: String) -> some View {
        switch group {
        case "Toko":
            ShopProfileSettingsView(model: shopProfile)
        case "Penjualan dan struk":
            SalesSettingsView(model: shopSettings, receiptTemplate: receiptTemplate)
        case "Printer":
            PrinterSettingsView(
                model: printerManager,
                shopName: storeName,
                headerText: receiptTemplate.trimmedHeader,
                footerText: receiptTemplate.trimmedFooter,
                sample: receiptTemplate.sampleReceipt
            )
        case "Data":
            BackupSettingsView(model: backupRestore)
        default:
            AboutSettingsView()
        }
    }
}

/// D22 · Toko: edit the store name and the optional phone number.
///
/// The same field rules as onboarding apply, the phone stays on the device,
/// and a saved name reaches Beranda through the session. Leaving without
/// Simpan discards the edits, like the PPN screen.
struct ShopProfileSettingsView: View {
    @ObservedObject var model: ShopProfileSettingsModel
    @FocusState private var nameFocused: Bool
    @FocusState private var phoneFocused: Bool

    var body: some View {
        Group {
            if model.isLoaded {
                editor
            } else if model.isLoading || !model.hasFinishedLoad {
                ProgressView("Memuat profil…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                unavailable
            }
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle("Toko")
        .task {
            await model.load()
            await receiptTemplate.load()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Selesai") {
                    nameFocused = false
                    phoneFocused = false
                }
                .tint(LumaTheme.forest)
            }
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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
                        .font(LumaTheme.body)
                        .tint(LumaTheme.forest)
                        .accessibilityIdentifier("settings-shop-phone-consent")

                        Text(PhoneRegistrationConsentMetadata.approvedPurposeSummary)
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)

                        if model.phoneConsent && model.phoneText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Isi nomor telepon di atas untuk mengirim, atau matikan agar tetap lokal.")
                                .font(LumaTheme.helper)
                                .foregroundStyle(LumaTheme.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text(model.phoneConsentStatusText)
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.65))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings-shop-phone-status")
                    }
                    .padding(12)
                    .background(LumaTheme.sage.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                        .stroke(LumaTheme.ink.opacity(0.1))
                )

                Text("Perubahan nama berlaku untuk Beranda dan struk berikutnya. Penjualan dan struk yang sudah tersimpan tidak berubah.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))

                if let confirmation = model.confirmationMessage {
                    Label(confirmation, systemImage: "checkmark.circle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.forest)
                }

                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                }

                Button {
                    nameFocused = false
                    phoneFocused = false
                    Task { _ = await model.save() }
                } label: {
                    if model.isSaving {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    } else {
                        Text("Simpan profil")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .disabled(model.isSaving || !model.hasChanges || !model.isNameFilled)
                .accessibilityIdentifier("settings-shop-save")
            }
            .padding(16)
        }
    }

    /// Shown when the shop profile cannot be read, so the owner never edits
    /// fields that have nothing behind them.
    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "storefront")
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

/// D22 · Penjualan dan struk: PPN toggle, rate field, and route to D19
/// Template struk.
///
/// Editing here can only affect the next sale. Committed sales keep their
/// stored rate and amount, so a saved receipt never changes.
struct SalesSettingsView: View {
    @ObservedObject var model: ShopSettingsModel
    @ObservedObject var receiptTemplate: ReceiptTemplateSettingsModel
    @FocusState private var rateFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Tambahkan PPN", isOn: $model.ppnEnabled)
                        .font(LumaTheme.body)
                        .tint(LumaTheme.forest)
                        .disabled(model.isSaving)
                        .accessibilityIdentifier("settings-ppn-toggle")

                    if model.ppnEnabled {
                        Text("Tarif PPN (%)")
                            .font(LumaTheme.helper.weight(.semibold))
                            .foregroundStyle(LumaTheme.ink)
                        TextField("Contoh: 11 atau 11,5", text: $model.rateText)
                            .font(LumaTheme.body)
                            .keyboardType(.decimalPad)
                            .submitLabel(.done)
                            .focused($rateFocused)
                            .padding(12)
                            .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("settings-ppn-rate")
                        if !model.isRateValid {
                            Text("Masukkan tarif antara 0 dan 100, maksimal dua angka desimal.")
                                .font(LumaTheme.helper)
                                .foregroundStyle(LumaTheme.amber)
                        }
                        Text("PPN dihitung dari subtotal setelah diskon.")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    } else {
                        Text("PPN mati. Penjualan dicatat tanpa pajak tambahan.")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                        .stroke(LumaTheme.ink.opacity(0.1))
                )

                Text("Setelan ini berlaku untuk penjualan berikutnya. Penjualan dan struk yang sudah tersimpan tidak berubah.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))

                NavigationLink {
                    ReceiptTemplateSettingsView(model: receiptTemplate)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Template struk")
                                .font(LumaTheme.body.weight(.semibold))
                                .foregroundStyle(LumaTheme.ink)
                            Text("Header, footer, dan pratinjau 58 mm · \(receiptTemplate.statusSummary)")
                                .font(LumaTheme.helper)
                                .foregroundStyle(LumaTheme.ink.opacity(0.65))
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(LumaTheme.ink.opacity(0.4))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                            .stroke(LumaTheme.ink.opacity(0.1))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-receipt-template-link")

                if let confirmation = model.confirmationMessage {
                    Label(confirmation, systemImage: "checkmark.circle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.forest)
                }

                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                }

                Button {
                    rateFocused = false
                    Task { _ = await model.save() }
                } label: {
                    if model.isSaving {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    } else {
                        Text("Simpan setelan")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .disabled(model.isSaving || !model.hasChanges || !model.isRateValid)
                .accessibilityIdentifier("settings-ppn-save")
            }
            .padding(16)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle("Penjualan dan struk")
        .task {
            await model.load()
            await receiptTemplate.load()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Selesai") { rateFocused = false }
                    .tint(LumaTheme.forest)
            }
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
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
            Text(message)
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)
                .multilineTextAlignment(.center)
            Text(detail)
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle(title)
    }
}

/// D22 · Tentang: the installed build and where the data lives.
struct AboutSettingsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    aboutRow(label: "Aplikasi", value: "Luma Retail")
                    aboutRow(label: "Versi", value: Self.versionText)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                        .stroke(LumaTheme.ink.opacity(0.1))
                )

                Text("Data toko, produk, dan penjualan tersimpan lokal di perangkat ini.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
            }
            .padding(16)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle("Tentang")
    }

    private func aboutRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
            Text(value)
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink)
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
