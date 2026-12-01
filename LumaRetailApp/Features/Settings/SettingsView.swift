import SwiftUI
import LumaDomain
import LumaStore

/// D22 Pengaturan with the grouped sections from the design brief: Toko,
/// Penjualan dan struk, Printer, Data, Tentang.
///
/// The store row shows the persisted shop name; Penjualan dan struk holds the
/// PPN setting (LR-3.1). The remaining subscreens arrive in later stories.
struct SettingsView: View {
    let storeName: String
    @ObservedObject var shopSettings: ShopSettingsModel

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
                                if group == "Toko" {
                                    Text(storeName)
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
        }
    }

    @ViewBuilder
    private func destination(for group: String) -> some View {
        if group == "Penjualan dan struk" {
            SalesSettingsView(model: shopSettings)
        } else {
            SettingsGroupDetailView(title: group, storeName: storeName)
        }
    }
}

/// D22 · Penjualan dan struk: PPN toggle plus the rate field.
///
/// Editing here can only affect the next sale. Committed sales keep their
/// stored rate and amount, so a saved receipt never changes.
struct SalesSettingsView: View {
    @ObservedObject var model: ShopSettingsModel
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
            }
            .padding(16)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle("Penjualan dan struk")
        .task { await model.load() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Selesai") { rateFocused = false }
                    .tint(LumaTheme.forest)
            }
        }
    }
}

/// Placeholder detail for one settings group.
struct SettingsGroupDetailView: View {
    let title: String
    let storeName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if title == "Toko" {
                Text(storeName)
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)
            }
            Text("Bagian \(title) tersedia di story berikutnya.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle(title)
    }
}
