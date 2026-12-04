import SwiftUI
import LumaStore

/// D03 · Pengaturan awal: Glacier Blue fixed Indonesia & Rupiah cards,
/// two-card PPN picker (`Ya, pakai PPN` / `Tidak pakai`), and rate field
/// shown when enabled (ONB-01/02).
struct InitialSettingsStepView: View {
    private static let focusClearanceID = "ppn-focus-clearance"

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
                .padding(.bottom, 4)
                .background(LumaTheme.surface)

            ScrollViewReader { scrollProxy in
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            Spacer(minLength: rateFocused ? 4 : LumaTheme.gutterLG)

                            VStack(alignment: .leading, spacing: rateFocused ? 16 : 20) {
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
                            .padding(.top, rateFocused ? 4 : LumaTheme.gutterMD)
                            .padding(.bottom, LumaTheme.gutterMD)

                            Spacer(minLength: rateFocused ? 64 : LumaTheme.gutterLG)

                            Color.clear
                                .frame(height: 1)
                                .id(Self.focusClearanceID)
                        }
                        .frame(minHeight: proxy.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: proxy.size.height) { oldHeight, newHeight in
                        if rateFocused, newHeight < oldHeight {
                            scrollProxy.scrollTo(Self.focusClearanceID, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: rateFocused) { _, focused in
                    guard focused else { return }
                    scrollRateCardIntoClearView(using: scrollProxy)
                }
                .onChange(of: errorText) { _, newError in
                    guard rateFocused, newError != nil else { return }
                    scrollProxy.scrollTo(Self.focusClearanceID, anchor: .bottom)
                }
            }

            // While the tariff field is focused, `Selesai` appears in the pinned
            // top header (avoiding iOS 26's floating `.keyboard` glass pill over
            // `%`) and the footer hides to give the scroll view full clearance
            // above the decimal keypad.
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
    }

    /// Progress dots and the Mulai jualan pill. Stitch D03 uses `pt-6 gap-4`
    /// and a 32 pt bottom margin; `.padding(.bottom, 4)` above the 34 pt safe
    /// area matches D01 and D02 closely to the Stitch reference.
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
        .padding(.top, 16)
        .padding(.bottom, 4)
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
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            if rateFocused {
                Button(action: doneEditingRate) {
                    Text("Selesai")
                        .font(LumaTheme.labelLG)
                        .foregroundStyle(LumaTheme.onPrimary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 36)
                        .background(LumaTheme.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .contentShape(Rectangle())
                .accessibilityLabel("Selesai")
                .accessibilityIdentifier("onboarding-ppn-done")
            }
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

                Image(systemName: "checkmark.circle")
                    .font(.system(size: 20, weight: .medium))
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

                Image(systemName: "checkmark.circle")
                    .font(.system(size: 20, weight: .medium))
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
                            .accessibilityIdentifier("onboarding-ppn-percent-unit")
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
                        .accessibilityIdentifier("onboarding-ppn-helper")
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
                        .font(.system(size: 22, weight: .medium))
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

    private func scrollRateCardIntoClearView(using scrollProxy: ScrollViewProxy) {
        scrollProxy.scrollTo(Self.focusClearanceID, anchor: .bottom)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            if rateFocused {
                scrollProxy.scrollTo(Self.focusClearanceID, anchor: .bottom)
            }
            try? await Task.sleep(for: .milliseconds(250))
            if rateFocused {
                withAnimation(.easeOut(duration: 0.16)) {
                    scrollProxy.scrollTo(Self.focusClearanceID, anchor: .bottom)
                }
            }
        }
    }

    private func doneEditingRate() {
        if session.draft.ppnEnabled {
            if let parsed = PPNPercent.basisPoints(from: rateText) {
                session.draft.ppnRateBasisPoints = parsed
                rateText = PPNPercent.text(fromBasisPoints: parsed)
                errorText = nil
            } else {
                session.draft.ppnRateBasisPoints = nil
                errorText = "Masukkan tarif PPN antara 0 dan 100, maksimal dua angka desimal."
            }
        }
        rateFocused = false
        Task { await session.persistDraft() }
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
