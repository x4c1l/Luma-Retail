import SwiftUI

/// D22 Pengaturan placeholder with the grouped sections from the design brief:
/// Toko, Penjualan dan struk, Printer, Data, Tentang. Subscreen content arrives
/// in later stories.
struct SettingsView: View {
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
                        NavigationLink(group) {
                            SettingsGroupDetailView(title: group)
                        }
                        .font(LumaTheme.body)
                        .frame(minHeight: LumaTheme.minimumHitTarget)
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

    var body: some View {
        Text("Bagian \(title) tersedia di story berikutnya.")
            .font(LumaTheme.body)
            .foregroundStyle(LumaTheme.ink.opacity(0.75))
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle(title)
    }
}
