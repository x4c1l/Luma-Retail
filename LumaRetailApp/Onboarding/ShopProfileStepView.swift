import SwiftUI
import LumaDomain
import LumaStore

/// D02 · Profil toko. Store name is required, phone number is optional and local
/// by default, and phone sharing uses a separate opt-in toggle below the number
/// with clear purpose and inline validation (IMG_4084 hierarchy, ONB-01..03).
struct ShopProfileStepView: View {
    @ObservedObject var session: AppSession

    @State private var nameError: String?
    @State private var phoneError: String?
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
                    note: "Wajib. Muncul di Beranda dan struk.",
                    icon: "storefront",
                    error: nameError,
                    errorIdentifier: "shop-name-error"
                ) {
                    TextField("Contoh: Warung Bu Sari", text: $session.draft.shopName)
                        .focused($focusedField, equals: .name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.next)
                        .onSubmit { handleNameNext() }
                        .accessibilityIdentifier("shop-name")
                }

                field(
                    label: "Nomor telepon (opsional)",
                    note: "Boleh dikosongkan. Disimpan di perangkat ini.",
                    icon: "phone",
                    error: phoneError,
                    errorIdentifier: "shop-phone-error"
                ) {
                    TextField("Contoh: 0812-3456-7890", text: phoneBinding)
                        .focused($focusedField, equals: .phone)
                        .keyboardType(.phonePad)
                        .submitLabel(.done)
                        .onSubmit { advance() }
                        .accessibilityIdentifier("shop-phone")
                }

                consentCard
            }
            .padding(24)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                OnboardingProgressBar(currentStep: 1, totalSteps: 2)

                Button(action: advance) {
                    Text("Lanjut")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("shop-next")
            }
            .padding(24)
            .background(LumaTheme.paper)
        }
        .onAppear { focusedField = .name }
        .onChange(of: session.draft.shopName) { _, newValue in
            guard nameError != nil else { return }
            if (try? ShopFieldValidator.normalizedName(newValue)) != nil {
                nameError = nil
            }
        }
        .onChange(of: session.draft.phone) { _, newValue in
            if newValue == nil, session.draft.phoneConsent {
                session.draft.phoneConsent = false
            }
            guard phoneError != nil else { return }
            if (try? ShopFieldValidator.normalizedPhone(newValue)) != nil || newValue == nil {
                phoneError = nil
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Selesai") {
                    validateFocusedFieldIfNeeded()
                    focusedField = nil
                }
                .tint(LumaTheme.forest)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    focusedField = nil
                    session.returnToWelcome()
                } label: {
                    Label("Kembali", systemImage: "chevron.left")
                        .font(LumaTheme.helper.weight(.semibold))
                }
                .tint(LumaTheme.forest)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .accessibilityIdentifier("shop-back")

                Spacer()

                Text("Langkah 1 dari 2")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }

            Text("Profil toko")
                .font(LumaTheme.screenTitle)
                .foregroundStyle(LumaTheme.ink)
                .accessibilityAddTraits(.isHeader)

            Text("Nama toko cukup untuk mulai berjualan. Semua data tetap di perangkat ini.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var consentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(PhoneRegistrationConsentMetadata.approvedPurposeSummary)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)

            Toggle(
                "Kirim nomor telepon toko (opsional)",
                isOn: $session.draft.phoneConsent
            )
            .font(LumaTheme.body)
            .tint(LumaTheme.forest)
            .accessibilityIdentifier("shop-phone-consent")

            if session.draft.phoneConsent && (session.draft.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Isi nomor telepon di atas untuk mengirim, atau biarkan mati agar tetap lokal.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("shop-phone-consent-note")
            } else {
                Text("Bawaan mati. Antrean tetap aman saat offline dan persetujuan bisa dicabut kapan saja di Pengaturan.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.sage.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
        .accessibilityIdentifier("shop-phone-consent-card")
    }

    private func field<Content: View>(
        label: String,
        note: String,
        icon: String,
        error: String?,
        errorIdentifier: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(LumaTheme.forest)
                    .accessibilityHidden(true)
                content()
                    .font(LumaTheme.body)
            }
            .padding(12)
            .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(error != nil ? LumaTheme.amber : LumaTheme.ink.opacity(0.12))
            )

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(errorIdentifier)
            } else {
                Text(note)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var phoneBinding: Binding<String> {
        Binding(
            get: { session.draft.phone ?? "" },
            set: { session.draft.phone = $0.isEmpty ? nil : $0 }
        )
    }

    private func handleNameNext() {
        do {
            session.draft.shopName = try ShopFieldValidator.normalizedName(session.draft.shopName)
            nameError = nil
            focusedField = .phone
        } catch {
            nameError = AppSession.message(for: error)
        }
    }

    private func validateFocusedFieldIfNeeded() {
        if focusedField == .phone {
            do {
                session.draft.phone = try ShopFieldValidator.normalizedPhone(session.draft.phone)
                phoneError = nil
            } catch {
                phoneError = AppSession.message(for: error)
            }
        }
    }

    private func advance() {
        var isValid = true
        do {
            session.draft.shopName = try ShopFieldValidator.normalizedName(session.draft.shopName)
            nameError = nil
        } catch {
            nameError = AppSession.message(for: error)
            isValid = false
        }

        do {
            session.draft.phone = try ShopFieldValidator.normalizedPhone(session.draft.phone)
            phoneError = nil
        } catch {
            phoneError = AppSession.message(for: error)
            isValid = false
        }

        guard isValid else { return }

        if session.draft.phone == nil {
            session.draft.phoneConsent = false
        }
        focusedField = nil
        Task { await session.advanceToInitialSettings() }
    }
}

/// Compact pill progress indicator shared between D02 and D03 (IMG_4084 / IMG_4087 pattern).
struct OnboardingProgressBar: View {
    let currentStep: Int
    let totalSteps: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...totalSteps, id: \.self) { step in
                Capsule()
                    .fill(step == currentStep ? LumaTheme.forest : LumaTheme.ink.opacity(0.16))
                    .frame(width: step == currentStep ? 24 : 8, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}
