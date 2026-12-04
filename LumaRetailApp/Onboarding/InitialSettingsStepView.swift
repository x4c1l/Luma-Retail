import SwiftUI
import LumaStore

/// D03 · Pengaturan awal: Glacier Blue fixed Indonesia & Rupiah cards,
/// two-card PPN picker (`Ya, pakai PPN` / `Tidak pakai`), and rate field
/// shown when enabled (ONB-01/02).
struct InitialSettingsStepView: View {
    @ObservedObject var session: AppSession
    /// CI gallery only: focuses the tariff field so the capture shows the
    /// keyboard-up layout. Production leaves this off and starts unfocused.
    var autoFocusRateField: Bool = false

    @State private var rateText = ""
    @State private var errorText: String?
    @FocusState private var rateFocused: Bool

    var body: some View {
        // Stitch D03 is `flex flex-col justify-between`: the header is pinned
        // at the top, the form (`my-auto py-4`) centres vertically for both
        // PPN states, and the progress dots + CTA sit at the bottom edge.
        VStack(spacing: 0) {
            header
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, 12)

            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: LumaTheme.gutterLG)

                        VStack(alignment: .leading, spacing: 20) {
                            localeSection

                            ppnSection

                            if let errorText {
                                Label(errorText, systemImage: "exclamationmark.triangle")
                                    .font(LumaTheme.labelSM)
                                    .foregroundStyle(LumaTheme.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("onboarding-ppn-error")
                            }
                        }
                        .padding(.horizontal, LumaTheme.gutterMD)
                        .padding(.vertical, LumaTheme.gutterMD)

                        Spacer(minLength: LumaTheme.gutterLG)
                    }
                    .frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            // While the tariff field is focused the keyboard's accessory
            // toolbar (`Selesai`) sits directly above the keyboard. Hiding the
            // footer keeps that toolbar from covering the CTA and gives the
            // scroll view the full space so the field is never clipped.
            if !rateFocused {
                footer
            }
        }
        .background(LumaTheme.surface.ignoresSafeArea())
        .onAppear {
            rateText = session.draft.ppnRateBasisPoints.map(PPNPercent.text(fromBasisPoints:)) ?? ""
            if autoFocusRateField {
                // Gallery only. Focus one beat after the first layout so the
                // seeded 11% is on screen before the keyboard slides in; the
                // capture script gives this screen a longer wait than the rest.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    rateFocused = true
                }
            }
        }
        .onChange(of: session.draft.ppnEnabled) { _, enabled in
            errorText = nil
            if !enabled {
                rateFocused = false
                session.draft.ppnRateBasisPoints = nil
            } else {
                if rateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    rateText = "11"
                }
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
                    .tint(LumaTheme.primary)
            }
        }
    }

    /// Progress dots and the Mulai jualan pill. Stitch D03 uses `pt-6 gap-4`
    /// and a 32 pt bottom margin; the home-indicator inset plus 8 pt keeps the
    /// pill at roughly the same distance from the bottom edge.
    private var footer: some View {
        VStack(spacing: LumaTheme.gutterMD) {
            OnboardingProgressBar(currentStep: 2, totalSteps: 2)

            Button(action: finish) {
                if session.isSaving {
                    ProgressView()
                        .tint(LumaTheme.onPrimary)
                } else {
                    Text("Mulai jualan")
                }
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            .accessibilityIdentifier("onboarding-finish")
            .disabled(session.isSaving)
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, LumaTheme.gutterLG)
        .padding(.bottom, 8)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                rateFocused = false
                session.returnToShopProfile()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(LumaTheme.navyInk)
                    .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Kembali ke Profil toko")
            .accessibilityIdentifier("onboarding-back")

            Text("Pengaturan awal")
                .lumaHeadlineLG()
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()
        }
    }

    private var localeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Wilayah & mata uang")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)

            HStack(spacing: 12) {
                Text("ID")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 40, height: 40)
                    .background(LumaTheme.background, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))

                Text("Indonesia")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)

                Spacer()

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(LumaTheme.glacierActive)
            }
            .padding(14)
            .glacierCard(background: LumaTheme.surface, borderColor: LumaTheme.outline, radius: LumaTheme.radiusLG)

            HStack(spacing: 12) {
                Text("Rp")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onPrimaryContainer)
                    .frame(width: 40, height: 40)
                    .background(LumaTheme.primaryContainer, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Rupiah (IDR)")
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text("Format Rp10.000 · 0,5 kg")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .monospacedDigit()
                }

                Spacer()

                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(LumaTheme.glacierActive)
            }
            .padding(14)
            .glacierCard(background: LumaTheme.surface, borderColor: LumaTheme.outline, radius: LumaTheme.radiusLG)
        }
    }

    private var ppnSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apakah toko memungut PPN?")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)

            HStack(spacing: 12) {
                ppnChoiceCard(
                    title: "Ya, pakai PPN",
                    icon: "checkmark.seal",
                    selected: session.draft.ppnEnabled,
                    identifier: "onboarding-ppn-yes"
                ) {
                    session.draft.ppnEnabled = true
                }

                ppnChoiceCard(
                    title: "Tidak pakai",
                    icon: "receipt",
                    selected: !session.draft.ppnEnabled,
                    identifier: "onboarding-ppn-no"
                ) {
                    session.draft.ppnEnabled = false
                }
            }
            .accessibilityIdentifier("onboarding-ppn-toggle")

            if session.draft.ppnEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tarif PPN (%)")
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.navyInk)

                    HStack(spacing: 8) {
                        TextField("11", text: $rateText)
                            .font(LumaTheme.bodyLG)
                            .foregroundStyle(LumaTheme.navyInk)
                            .monospacedDigit()
                            .keyboardType(.decimalPad)
                            .submitLabel(.done)
                            .onSubmit { finish() }
                            .focused($rateFocused)
                            .accessibilityIdentifier("onboarding-ppn-rate")

                        Text("%")
                            .font(LumaTheme.labelLG)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: errorText != nil ? LumaTheme.warning : (rateFocused ? LumaTheme.glacierActive : LumaTheme.outline),
                        lineWidth: (errorText != nil || rateFocused) ? 1.5 : 1,
                        radius: LumaTheme.radiusMD
                    )

                    Text("Diskon transaksi dihitung sebelum PPN.")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(LumaTheme.gutterMD)
                .glacierCard(
                    background: LumaTheme.background,
                    borderColor: LumaTheme.outlineVariant,
                    radius: LumaTheme.radiusLG
                )
            }
        }
    }

    private func ppnChoiceCard(
        title: String,
        icon: String,
        selected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(selected ? LumaTheme.onPrimary : LumaTheme.primary)
                        .frame(width: 40, height: 40)
                        .background(
                            selected ? LumaTheme.primary : LumaTheme.background,
                            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                        )

                    Spacer()

                    ZStack {
                        Circle()
                            .fill(selected ? LumaTheme.glacierActive : Color.clear)
                            .frame(width: 20, height: 20)
                        Circle()
                            .stroke(selected ? LumaTheme.glacierActive : LumaTheme.outline, lineWidth: 2)
                            .frame(width: 20, height: 20)
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(LumaTheme.onPrimary)
                        }
                    }
                }

                Text(title)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .multilineTextAlignment(.leading)
            }
            .padding(LumaTheme.gutterMD)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .glacierCard(
                background: selected ? LumaTheme.primaryContainer.opacity(0.35) : LumaTheme.surface,
                borderColor: selected ? LumaTheme.glacierActive : LumaTheme.outline,
                lineWidth: selected ? 2 : 1,
                radius: LumaTheme.radiusLG
            )
            .contentShape(RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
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
