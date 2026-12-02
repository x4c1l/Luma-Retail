import SwiftUI
import LumaStore

/// D03 · Pengaturan awal. Fixed Indonesia · Rupiah summary, PPN toggle OFF by
/// default revealing percentage entry with inline validation only when active,
/// and offline-capable Mulai jualan completion (IMG_4087 hierarchy, ONB-01/02).
struct InitialSettingsStepView: View {
    @ObservedObject var session: AppSession

    @State private var rateText = ""
    @State private var errorText: String?
    @FocusState private var rateFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                localeCard

                ppnCard

                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("onboarding-ppn-error")
                }
            }
            .padding(24)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                OnboardingProgressBar(currentStep: 2, totalSteps: 2)

                Button(action: finish) {
                    if session.isSaving {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    } else {
                        Text("Mulai jualan")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("onboarding-finish")
                .disabled(session.isSaving)
            }
            .padding(24)
            .background(LumaTheme.paper)
        }
        .onAppear {
            rateText = session.draft.ppnRateBasisPoints.map(PPNPercent.text(fromBasisPoints:)) ?? ""
        }
        .onChange(of: session.draft.ppnEnabled) { _, enabled in
            errorText = nil
            if !enabled {
                rateFocused = false
                session.draft.ppnRateBasisPoints = nil
            } else {
                session.draft.ppnRateBasisPoints = PPNPercent.basisPoints(from: rateText)
            }
            Task { await session.persistDraft() }
        }
        .onChange(of: rateText) { _, newValue in
            let parsed = PPNPercent.basisPoints(from: newValue)
            session.draft.ppnRateBasisPoints = parsed
            if session.draft.ppnEnabled && !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorText = parsed == nil
                    ? "Masukkan tarif PPN antara 0 dan 100, maksimal dua angka desimal."
                    : nil
            } else if parsed != nil {
                errorText = nil
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Selesai") { rateFocused = false }
                    .tint(LumaTheme.forest)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    rateFocused = false
                    session.returnToShopProfile()
                } label: {
                    Label("Kembali", systemImage: "chevron.left")
                        .font(LumaTheme.helper.weight(.semibold))
                }
                .tint(LumaTheme.forest)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .accessibilityIdentifier("onboarding-back")

                Spacer()

                Text("Langkah 2 dari 2")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }

            Text("Pengaturan awal")
                .font(LumaTheme.screenTitle)
                .foregroundStyle(LumaTheme.ink)
                .accessibilityAddTraits(.isHeader)

            Text("Bahasa dan mata uang tetap untuk V1. PPN bisa dinyalakan sekarang atau nanti.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var localeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Indonesia · Rupiah", systemImage: "globe.asia.australia")
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                Spacer()
                Text("IDR")
                    .font(LumaTheme.helper.weight(.semibold))
                    .foregroundStyle(LumaTheme.forest)
            }
            if !session.draft.shopName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Toko: \(session.draft.shopName)")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
    }

    private var ppnCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Tambahkan PPN", isOn: $session.draft.ppnEnabled)
                .font(LumaTheme.body.weight(.semibold))
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("onboarding-ppn-toggle")

            if session.draft.ppnEnabled {
                Text("Tarif PPN (%)")
                    .font(LumaTheme.helper.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                TextField("Contoh: 11 atau 11,5", text: $rateText)
                    .font(LumaTheme.body)
                    .keyboardType(.decimalPad)
                    .submitLabel(.done)
                    .onSubmit { finish() }
                    .focused($rateFocused)
                    .padding(12)
                    .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(errorText != nil ? LumaTheme.amber : LumaTheme.ink.opacity(0.12))
                    )
                    .accessibilityIdentifier("onboarding-ppn-rate")
                Text("Berlaku untuk penjualan berikutnya. Bisa diubah di Pengaturan.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("PPN mati. Penjualan dicatat tanpa pajak tambahan.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(LumaTheme.ink.opacity(0.12))
        )
    }

    private func finish() {
        if session.draft.ppnEnabled {
            guard let basisPoints = PPNPercent.basisPoints(from: rateText) else {
                errorText = "Masukkan tarif PPN antara 0 dan 100, maksimal dua angka desimal."
                return
            }
            session.draft.ppnRateBasisPoints = basisPoints
        } else {
            session.draft.ppnRateBasisPoints = nil
        }

        errorText = nil
        rateFocused = false
        Task {
            if let message = await session.finishOnboarding() {
                errorText = message
            }
        }
    }
}
