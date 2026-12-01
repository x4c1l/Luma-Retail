import SwiftUI
import LumaStore

/// D03 · Pengaturan awal. Locale and currency are fixed for V1, PPN starts
/// disabled, and the rate field only appears when PPN is on.
struct InitialSettingsStepView: View {
    @ObservedObject var session: AppSession

    @State private var rateText = ""
    @State private var errorText: String?
    @FocusState private var rateFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                HStack {
                    Text("Indonesia · Rupiah")
                        .font(LumaTheme.body.weight(.semibold))
                        .foregroundStyle(LumaTheme.ink)
                    Spacer()
                    Text("IDR")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
                .padding(16)
                .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Tambahkan PPN", isOn: $session.draft.ppnEnabled)
                        .font(LumaTheme.body)
                        .tint(LumaTheme.forest)

                    if session.draft.ppnEnabled {
                        Text("Tarif PPN (%)")
                            .font(LumaTheme.helper.weight(.semibold))
                            .foregroundStyle(LumaTheme.ink)
                        TextField("Contoh: 11 atau 11,5", text: $rateText)
                            .font(LumaTheme.body)
                            .keyboardType(.decimalPad)
                            .submitLabel(.done)
                            .focused($rateFocused)
                            .padding(12)
                            .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: 12))
                        Text("Berlaku untuk penjualan berikutnya. Bisa diubah di Pengaturan.")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    } else {
                        Text("PPN mati. Penjualan dicatat tanpa pajak tambahan.")
                            .font(LumaTheme.helper)
                            .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    }
                }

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
            .padding(24)
            .background(LumaTheme.paper)
        }
        .onAppear {
            rateText = session.draft.ppnRateBasisPoints.map(PPNPercent.text(fromBasisPoints:)) ?? ""
        }
        .onChange(of: rateText) { _, newValue in
            session.draft.ppnRateBasisPoints = PPNPercent.basisPoints(from: newValue)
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
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Langkah 2 dari 2")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
                Spacer()
                Button("Kembali") { session.returnToShopProfile() }
                    .font(LumaTheme.helper)
                    .tint(LumaTheme.forest)
            }
            Text("Pengaturan awal")
                .font(LumaTheme.screenTitle)
                .foregroundStyle(LumaTheme.ink)
            Text("Bahasa dan mata uang tetap untuk V1. PPN bisa dinyalakan sekarang atau nanti.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
        }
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
