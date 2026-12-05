import SwiftUI
import LumaDomain
import LumaStore

/// D02 · Profil toko: Glacier Blue top bar, storefront illustration, icon-prefixed
/// inputs (store name required, optional local phone), and separate opt-in consent
/// toggle card below the number (ONB-01..03, TR §7).
struct ShopProfileStepView: View {
    @ObservedObject var session: AppSession
    /// Production focuses the store-name field so the owner can type right
    /// away. The CI gallery turns that off so the capture shows the page
    /// instead of the keyboard's first-run QuickPath panel; consent, validation
    /// and the focus behaviour itself are unchanged.
    var autoFocusNameField: Bool = true

    @State private var nameError: String?
    @State private var phoneError: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case name
        case phone
    }

    private var previewStoreTitle: String {
        let trimmed = session.draft.shopName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Toko Anda" : trimmed
    }

    var body: some View {
        // Stitch D02 is `flex flex-col justify-between`: the header is pinned
        // at the top, the illustration + form (`my-auto py-4`) centre in the
        // space above the footer, and the footer sits at the bottom edge.
        VStack(spacing: 0) {
            header
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, 12)

            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: LumaTheme.gutterLG)

                        VStack(alignment: .leading, spacing: 20) {
                            HStack {
                                Spacer()
                                ProfileStorefrontArtwork(title: previewStoreTitle)
                                    .frame(width: 248, height: 148)
                                    .accessibilityHidden(true)
                                Spacer()
                            }
                            .padding(.vertical, 4)

                            VStack(alignment: .leading, spacing: 14) {
                                iconField(
                                    icon: "storefront",
                                    iconColor: LumaTheme.primary,
                                    isFocused: focusedField == .name,
                                    error: nameError,
                                    errorIdentifier: "shop-name-error"
                                ) {
                                    TextField("Nama toko (wajib)", text: $session.draft.shopName)
                                        .focused($focusedField, equals: .name)
                                        .textInputAutocapitalization(.words)
                                        .submitLabel(.next)
                                        .onSubmit { handleNameNext() }
                                        .accessibilityLabel("Nama toko")
                                        .accessibilityIdentifier("shop-name")
                                }

                                iconField(
                                    icon: "phone",
                                    iconColor: LumaTheme.onSurfaceVariant,
                                    isFocused: focusedField == .phone,
                                    error: phoneError,
                                    errorIdentifier: "shop-phone-error"
                                ) {
                                    TextField("Nomor telepon (opsional)", text: phoneBinding)
                                        .focused($focusedField, equals: .phone)
                                        .keyboardType(.phonePad)
                                        .submitLabel(.done)
                                        .onSubmit { advance() }
                                        .monospacedDigit()
                                        .accessibilityLabel("Nomor telepon")
                                        .accessibilityIdentifier("shop-phone")
                                }

                                consentCard
                            }
                        }
                        .padding(.horizontal, LumaTheme.gutterMD)

                        Spacer(minLength: LumaTheme.gutterLG)
                    }
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(LumaTheme.surface.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: LumaTheme.gutterMD) {
                OnboardingProgressBar(currentStep: 1, totalSteps: 2)

                Button(action: advance) {
                    Text("Lanjut")
                }
                .buttonStyle(GlacierPrimaryPillButtonStyle())
                .accessibilityIdentifier("shop-next")
            }
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .background(LumaTheme.surface)
        }
        .onAppear {
            if autoFocusNameField {
                focusedField = .name
            }
        }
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
                .tint(LumaTheme.primary)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                focusedField = nil
                session.returnToWelcome()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(LumaTheme.navyInk)
                    .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Kembali ke Welcome")
            .accessibilityIdentifier("shop-back")

            Text("Profil toko")
                .lumaHeadlineLG()
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()
        }
    }

    private var consentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $session.draft.phoneConsent) {
                Text("Simpan nomor Toko")
                    .font(LumaTheme.labelLG)
                    .foregroundStyle(LumaTheme.navyInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .tint(LumaTheme.glacierActive)
            .frame(minHeight: LumaTheme.minimumHitTarget)
            .accessibilityLabel("Persetujuan pengiriman nomor toko")
            .accessibilityIdentifier("shop-phone-consent")

            Text(PhoneRegistrationConsentMetadata.approvedPurposeSummary)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)

            if session.draft.phoneConsent && (session.draft.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Label(
                    "Isi nomor telepon di atas untuk mengirim, atau biarkan mati agar tetap lokal.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("shop-phone-consent-note")
            }
        }
        .padding(LumaTheme.gutterMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.background,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusLG
        )
        .accessibilityIdentifier("shop-phone-consent-card")
    }

    private func iconField<Content: View>(
        icon: String,
        iconColor: Color,
        isFocused: Bool,
        error: String?,
        errorIdentifier: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 24)
                    .accessibilityHidden(true)

                content()
                    .font(LumaTheme.bodyLG)
                    .foregroundStyle(LumaTheme.navyInk)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: LumaTheme.primaryPillHeight)
            .glacierCard(
                background: LumaTheme.surface,
                borderColor: error != nil
                    ? LumaTheme.warning
                    : (isFocused ? LumaTheme.glacierActive : LumaTheme.outline),
                lineWidth: (error != nil || isFocused) ? 1.5 : 1,
                radius: LumaTheme.radiusLG
            )

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(errorIdentifier)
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

/// Glacier Blue storefront illustration for D02 (`248x148`).
private struct ProfileStorefrontArtwork: View {
    let title: String

    var body: some View {
        ZStack {
            Canvas { context, size in
                let sx = size.width / 248
                let sy = size.height / 148
                func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rx: CGFloat = 0) -> Path {
                    Path(roundedRect: CGRect(x: x * sx, y: y * sy, width: w * sx, height: h * sy), cornerRadius: rx * sx)
                }

                let frame = rect(20, 16, 184, 118, 14)
                context.fill(frame, with: .color(LumaTheme.background))
                context.stroke(frame, with: .color(LumaTheme.outline), lineWidth: 1.5 * sx)

                // Navy awning top + 7 scallops
                context.fill(rect(20, 16, 184, 22, 10), with: .color(LumaTheme.primary))
                context.fill(rect(20, 28, 184, 10, 0), with: .color(LumaTheme.primary))
                let scallops: [(CGFloat, CGFloat)] = [(20, 26), (46, 26), (72, 26), (98, 28), (126, 26), (152, 26), (178, 26)]
                for (index, scallop) in scallops.enumerated() {
                    let color = index.isMultiple(of: 2) ? LumaTheme.glacierHighlight : LumaTheme.primaryContainer
                    var path = Path()
                    let x0 = scallop.0 * sx
                    let w = scallop.1 * sx
                    path.move(to: CGPoint(x: x0, y: 38 * sy))
                    path.addLine(to: CGPoint(x: x0 + w, y: 38 * sy))
                    path.addLine(to: CGPoint(x: x0 + w, y: 45 * sy))
                    path.addQuadCurve(to: CGPoint(x: x0, y: 45 * sy), control: CGPoint(x: x0 + w / 2, y: 57 * sy))
                    path.closeSubpath()
                    context.fill(path, with: .color(color))
                }

                // 3 Mini Item Tiles
                let tiles: [CGFloat] = [34, 89, 144]
                for (index, x) in tiles.enumerated() {
                    let card = rect(x, 84, 46, 40, 8)
                    context.fill(card, with: .color(LumaTheme.surface))
                    context.stroke(card, with: .color(LumaTheme.outlineVariant), lineWidth: 1)
                    if index == 0 {
                        context.fill(rect(x + 10, 94, 26, 14, 3), with: .color(LumaTheme.glacierHighlight.opacity(0.35)))
                    } else if index == 1 {
                        context.fill(
                            Path(ellipseIn: CGRect(x: 104 * sx, y: 93 * sy, width: 16 * sx, height: 16 * sy)),
                            with: .color(LumaTheme.glacierActive.opacity(0.25))
                        )
                    } else {
                        context.fill(rect(x + 11, 94, 24, 14, 3), with: .color(LumaTheme.primaryContainer))
                    }
                    context.fill(rect(x + 8, 114, 30, 4, 2), with: .color(LumaTheme.primary.opacity(0.4)))
                }

                // Small pot plant
                context.fill(rect(212, 114, 18, 20, 6), with: .color(LumaTheme.primary))
                context.fill(
                    Path(ellipseIn: CGRect(x: 209 * sx, y: 94 * sy, width: 12 * sx, height: 18 * sy)),
                    with: .color(LumaTheme.glacierHighlight)
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: 220 * sx, y: 93 * sy, width: 12 * sx, height: 18 * sy)),
                    with: .color(LumaTheme.glacierActive)
                )
            }

            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(LumaTheme.navyInk)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 156)
                .position(x: 112, y: 69)
        }
    }
}

/// Pill progress indicator shared between D02 and D03 (`Langkah X dari 2`).
struct OnboardingProgressBar: View {
    let currentStep: Int
    let totalSteps: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...totalSteps, id: \.self) { step in
                Capsule()
                    .fill(step == currentStep ? LumaTheme.primary : LumaTheme.outline)
                    .frame(width: step == currentStep ? 24 : 6, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Langkah \(currentStep) dari \(totalSteps)")
    }
}
