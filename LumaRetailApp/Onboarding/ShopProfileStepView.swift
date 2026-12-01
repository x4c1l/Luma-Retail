import SwiftUI
import LumaStore

/// D02 · Profil toko. Store name is required, the phone number is optional and
/// stays on the device, and continuation writes the draft before moving on.
struct ShopProfileStepView: View {
    @ObservedObject var session: AppSession

    @State private var errorText: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case name
        case phone
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                field(
                    label: "Nama toko",
                    note: "Wajib. Muncul di Beranda dan struk."
                ) {
                    TextField("Contoh: Warung Bu Sari", text: $session.draft.shopName)
                        .focused($focusedField, equals: .name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .phone }
                        .accessibilityIdentifier("shop-name")
                }

                field(
                    label: "Nomor telepon (opsional)",
                    note: "Hanya disimpan di perangkat ini."
                ) {
                    TextField("Contoh: 0812-3456-7890", text: phoneBinding)
                        .focused($focusedField, equals: .phone)
                        .keyboardType(.phonePad)
                }

                Toggle("Simpan nomor untuk pengingat lokal", isOn: $session.draft.phoneConsent)
                    .font(LumaTheme.body)
                    .tint(LumaTheme.forest)

                if let errorText {
                    Text(errorText)
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                }
            }
            .padding(24)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            Button(action: advance) {
                Text("Lanjut")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(LumaTheme.forest)
            .accessibilityIdentifier("shop-next")
            .padding(24)
            .background(LumaTheme.paper)
        }
        .onAppear { focusedField = .name }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Selesai") { focusedField = nil }
                    .tint(LumaTheme.forest)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Langkah 1 dari 2")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
            Text("Profil toko")
                .font(LumaTheme.screenTitle)
                .foregroundStyle(LumaTheme.ink)
            Text("Nama toko cukup untuk mulai berjualan. Semua data tetap di perangkat ini.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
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

    private var phoneBinding: Binding<String> {
        Binding(
            get: { session.draft.phone ?? "" },
            set: { session.draft.phone = $0.isEmpty ? nil : $0 }
        )
    }

    private func advance() {
        do {
            session.draft.shopName = try ShopFieldValidator.normalizedName(session.draft.shopName)
            session.draft.phone = try ShopFieldValidator.normalizedPhone(session.draft.phone)
        } catch {
            errorText = AppSession.message(for: error)
            return
        }
        errorText = nil
        focusedField = nil
        Task { await session.advanceToInitialSettings() }
    }
}
