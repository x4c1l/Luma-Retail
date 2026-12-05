import SwiftUI
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// D01 · Welcome: Glacier Blue warung storefront artwork, Luma Retail title,
/// offline V1 capability pills, primary Mulai pill CTA, and Pulihkan cadangan
/// connected to D25 (ONB-01, DAT-01).
struct WelcomeView: View {
    let onStart: () -> Void
    @ObservedObject var backupRestore: BackupRestoreModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let highlights: [(icon: String, label: String)] = [
        ("receipt", "Kasir"),
        ("shippingbox", "Kelola Stok"),
        ("wifi.slash", "Offline mode")
    ]

    var body: some View {
        // Stitch D01 is `flex flex-col justify-between` with a `my-auto` main
        // block: the illustration/brand/pills centre in the space above the
        // footer, and the footer sits at the bottom edge (`pb-8`). Keeping the
        // footer outside the scroll view pins the CTAs the same way while the
        // hero still scrolls at large Dynamic Type sizes.
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: LumaTheme.gutterLG)

                        hero

                        Spacer(minLength: LumaTheme.gutterLG)
                    }
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            footer
        }
        .background(LumaTheme.surface.ignoresSafeArea())
        #if canImport(UniformTypeIdentifiers)
        .fileImporter(
            isPresented: $backupRestore.isImporterPresented,
            allowedContentTypes: [.lumaBackup, .json, .data],
            allowsMultipleSelection: false
        ) { result in
            Task { await backupRestore.handleImportResult(result) }
        }
        #endif
        .sheet(isPresented: Binding(
            get: { backupRestore.stagedPreview != nil },
            set: { if !$0 { backupRestore.cancelRestore() } }
        )) {
            if let preview = backupRestore.stagedPreview {
                RestoreReviewSheet(
                    preview: preview,
                    hasExistingShop: false,
                    isRestoring: backupRestore.isRestoring,
                    onConfirm: { Task { await backupRestore.confirmRestore() } },
                    onCancel: { backupRestore.cancelRestore() }
                )
            }
        }
    }

    /// Illustration, brand title, and capability pills. Stitch D01 uses a
    /// 24 pt gap (`gap-6`) between the three blocks.
    private var hero: some View {
        VStack(spacing: LumaTheme.gutterLG) {
            WelcomeStorefrontArtwork()
                .frame(width: 310, height: 200)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Luma Retail")
                    .font(LumaTheme.displayLG)
                    .foregroundStyle(LumaTheme.navyInk)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                Text("Kasir warung cepat dalam genggaman")
                    .font(LumaTheme.bodyLG)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            highlightsRow
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .frame(maxWidth: .infinity)
    }

    /// Three capability pills on one line at standard sizes, matching Stitch
    /// D01 (`flex ... gap-1.5`). Only large Dynamic Type falls back to a
    /// vertical stack so the labels never truncate.
    private var highlightsRow: some View {
        let layout: AnyLayout = dynamicTypeSize.isAccessibilitySize || dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: LumaTheme.gutterSM))
            : AnyLayout(HStackLayout(spacing: LumaTheme.gutterSM))
        return layout {
            ForEach(highlights, id: \.label) { item in
                highlightPill(icon: item.icon, label: item.label)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Stacked Mulai / Pulihkan cadangan pills, pinned above the home
    /// indicator. Stitch D01 uses a 12 pt gap and a 32 pt bottom margin;
    /// `.padding(.bottom, 4)` sits as close as possible inside the safe area
    /// and matches D02 and D03.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let errorMessage = backupRestore.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("welcome-restore-error")
            }

            Button(action: onStart) {
                Text("Mulai")
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle())
            .disabled(backupRestore.isInspecting || backupRestore.isRestoring)
            .accessibilityIdentifier("welcome-start")

            Button {
                backupRestore.clearMessages()
                backupRestore.isImporterPresented = true
            } label: {
                if backupRestore.isInspecting {
                    ProgressView()
                        .tint(LumaTheme.primary)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.system(size: 20, weight: .medium))
                            .accessibilityHidden(true)
                        Text("Pulihkan cadangan")
                    }
                }
            }
            .buttonStyle(GlacierSecondaryPillButtonStyle())
            .disabled(backupRestore.isInspecting || backupRestore.isRestoring)
            .accessibilityIdentifier("welcome-restore")
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func highlightPill(icon: String, label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .accessibilityHidden(true)
            Text(label)
                .font(LumaTheme.labelSM)
                .lineLimit(1)
        }
        .foregroundStyle(LumaTheme.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .fixedSize(horizontal: true, vertical: false)
        .background(LumaTheme.background, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Glacier Blue warung storefront artwork matched to Stitch D01 markup (`310x200`).
private struct WelcomeStorefrontArtwork: View {
    var body: some View {
        ZStack {
            Canvas { context, size in
                let sx = size.width / 310
                let sy = size.height / 200
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: x * sx, y: y * sy)
                }
                func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rx: CGFloat = 0) -> Path {
                    Path(roundedRect: CGRect(x: x * sx, y: y * sy, width: w * sx, height: h * sy), cornerRadius: rx * sx)
                }

                // Soft clouds (exact Stitch D01 flat-bottom cubic SVG paths)
                var cloud1 = Path()
                cloud1.move(to: pt(98, 44))
                cloud1.addCurve(to: pt(114, 28), control1: pt(98, 35.163), control2: pt(105.163, 28))
                cloud1.addCurve(to: pt(125.3, 32.7), control1: pt(118.4, 28), control2: pt(122.4, 29.8))
                cloud1.addCurve(to: pt(133, 31), control1: pt(127.6, 31.6), control2: pt(130.2, 31))
                cloud1.addCurve(to: pt(150, 48), control1: pt(142.389, 31), control2: pt(150, 38.611))
                cloud1.addLine(to: pt(90, 48))
                cloud1.addCurve(to: pt(98, 44), control1: pt(90, 45.8), control2: pt(93.6, 44))
                cloud1.closeSubpath()
                context.fill(cloud1, with: .color(LumaTheme.primaryContainer))

                var cloud2 = Path()
                cloud2.move(to: pt(222, 68))
                cloud2.addCurve(to: pt(232, 58), control1: pt(222, 62.477), control2: pt(226.477, 58))
                cloud2.addCurve(to: pt(239, 60.8), control1: pt(234.7, 58), control2: pt(237.2, 59.1))
                cloud2.addCurve(to: pt(244, 60), control1: pt(240.5, 60.3), control2: pt(242.2, 60))
                cloud2.addCurve(to: pt(256, 72), control1: pt(250.627, 60), control2: pt(256, 65.373))
                cloud2.addLine(to: pt(214, 72))
                cloud2.addCurve(to: pt(222, 68), control1: pt(214, 69.8), control2: pt(217.6, 68))
                cloud2.closeSubpath()
                context.fill(cloud2, with: .color(LumaTheme.primaryContainer))

                var cloud3 = Path()
                cloud3.move(to: pt(30, 82))
                cloud3.addCurve(to: pt(38, 74), control1: pt(30, 77.582), control2: pt(33.582, 74))
                cloud3.addCurve(to: pt(45.8, 80.3), control1: pt(41.8, 74), control2: pt(45, 76.7))
                cloud3.addCurve(to: pt(48, 80), control1: pt(46.5, 80.1), control2: pt(47.2, 80))
                cloud3.addCurve(to: pt(54, 86), control1: pt(51.314, 80), control2: pt(54, 82.686))
                cloud3.addLine(to: pt(24, 86))
                cloud3.addCurve(to: pt(30, 82), control1: pt(24, 83.8), control2: pt(26.7, 82))
                cloud3.closeSubpath()
                context.fill(cloud3, with: .color(LumaTheme.primaryContainer))

                // Ground foliage
                context.fill(
                    Path(ellipseIn: CGRect(x: 34 * sx, y: 136 * sy, width: 88 * sx, height: 40 * sy)),
                    with: .color(LumaTheme.glacierHighlight)
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: 188 * sx, y: 136 * sy, width: 88 * sx, height: 40 * sy)),
                    with: .color(LumaTheme.glacierHighlight)
                )

                // Trees
                let trees: [(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, cx: CGFloat, cy: CGFloat, r: CGFloat, trunkY: CGFloat)] = [
                    (34, 132, 22, 36, 45, 126, 10, 128),
                    (58, 118, 26, 48, 71, 112, 11, 116),
                    (226, 118, 26, 48, 239, 112, 11, 116),
                    (256, 132, 22, 36, 267, 126, 10, 128)
                ]
                for tree in trees {
                    context.fill(rect(tree.x, tree.y, tree.w, tree.h, tree.w / 2), with: .color(LumaTheme.primaryContainer))
                    context.fill(
                        Path(ellipseIn: CGRect(x: (tree.cx - tree.r) * sx, y: (tree.cy - tree.r) * sy, width: tree.r * 2 * sx, height: tree.r * 2 * sy)),
                        with: .color(LumaTheme.primaryContainer)
                    )
                    var trunk = Path()
                    trunk.move(to: CGPoint(x: tree.cx * sx, y: tree.trunkY * sy))
                    trunk.addLine(to: CGPoint(x: tree.cx * sx, y: 166 * sy))
                    context.stroke(trunk, with: .color(LumaTheme.glacierActive), style: StrokeStyle(lineWidth: 1.5 * sx, lineCap: .round))
                }

                // Building & plinth
                context.fill(rect(82, 88, 146, 80, 4), with: .color(LumaTheme.glacierHighlight))
                context.fill(rect(76, 164, 158, 8, 3), with: .color(LumaTheme.primary))

                // Roof & striped awning
                context.fill(rect(82, 64, 146, 16, 4), with: .color(LumaTheme.primaryContainer))
                context.fill(rect(82, 64, 146, 6, 3), with: .color(LumaTheme.glacierHighlight))
                let awningXs: [(CGFloat, CGFloat)] = [(82, 16), (98, 16), (114, 16), (130, 16), (146, 18), (164, 16), (180, 16), (196, 16), (212, 16)]
                for (index, stripe) in awningXs.enumerated() {
                    let color = index.isMultiple(of: 2) ? LumaTheme.background : LumaTheme.primary
                    let x0 = stripe.0
                    let x1 = stripe.0 + stripe.1
                    let xMid = stripe.0 + stripe.1 / 2
                    var path = Path()
                    path.move(to: pt(x0, 80))
                    path.addLine(to: pt(x1, 80))
                    path.addLine(to: pt(x1, 96))
                    path.addCurve(to: pt(xMid, 104), control1: pt(x1, 100.418), control2: pt(x1 - 3.582, 104))
                    path.addCurve(to: pt(x0, 96), control1: pt(x0 + 3.582, 104), control2: pt(x0, 100.418))
                    path.closeSubpath()
                    context.fill(path, with: .color(color))
                }

                // Door + BUKA sign frame
                context.fill(rect(98, 116, 34, 48, 3), with: .color(LumaTheme.primaryContainer))
                context.fill(rect(102, 120, 26, 12, 2), with: .color(LumaTheme.surface))
                context.fill(rect(102, 136, 26, 24, 2), with: .color(LumaTheme.background))

                // Shop window + diagonal reflections
                context.fill(rect(142, 116, 72, 36, 3), with: .color(LumaTheme.background))
                var shine1 = Path()
                shine1.move(to: CGPoint(x: 148 * sx, y: 152 * sy))
                shine1.addLine(to: CGPoint(x: 166 * sx, y: 116 * sy))
                shine1.addLine(to: CGPoint(x: 176 * sx, y: 116 * sy))
                shine1.addLine(to: CGPoint(x: 158 * sx, y: 152 * sy))
                shine1.closeSubpath()
                context.fill(shine1, with: .color(LumaTheme.primaryContainer.opacity(0.65)))

                var shine2 = Path()
                shine2.move(to: CGPoint(x: 172 * sx, y: 152 * sy))
                shine2.addLine(to: CGPoint(x: 190 * sx, y: 116 * sy))
                shine2.addLine(to: CGPoint(x: 198 * sx, y: 116 * sy))
                shine2.addLine(to: CGPoint(x: 180 * sx, y: 152 * sy))
                shine2.closeSubpath()
                context.fill(shine2, with: .color(LumaTheme.primaryContainer.opacity(0.65)))

                // Ground dash line
                var ground = Path()
                for seg in [(14, 36), (46, 264), (274, 296)] {
                    ground.move(to: CGPoint(x: CGFloat(seg.0) * sx, y: 176 * sy))
                    ground.addLine(to: CGPoint(x: CGFloat(seg.1) * sx, y: 176 * sy))
                }
                context.stroke(ground, with: .color(LumaTheme.primaryContainer), style: StrokeStyle(lineWidth: 2.5 * sx, lineCap: .round))
            }

            Text("BUKA")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(LumaTheme.primary)
                .position(x: 115, y: 126)
        }
    }
}
