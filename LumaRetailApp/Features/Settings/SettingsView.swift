import SwiftUI

/// D22 Pengaturan placeholder with the grouped sections from the design brief:
/// Toko, Penjualan dan struk, Printer, Data, Tentang. The Toko row already
/// shows the persisted shop name; subscreen content arrives in later stories.
struct SettingsView: View {
    let storeName: String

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
                            SettingsGroupDetailView(title: group, storeName: storeName)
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
                            .frame(minHeight: LumaTheme.minimumHitTarget, alignment: .leading)
                        }
                    }
                } footer: {
                    Text("Isi tiap grup tersedia di story berikutnya.")
                        .font(LumaTheme.helper)
                }
            }
            .scrollContentBackground(.hidden)
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Pengaturan")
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
