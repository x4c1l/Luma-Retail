import SwiftUI

/// D01 welcome placeholder: Luma wordmark, purpose line, primary Mulai action
/// and a disabled Pulihkan cadangan placeholder. Real setup and restore arrive
/// in later stories.
struct WelcomeView: View {
    let onStart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer(minLength: 0)

            Text("Luma")
                .font(.system(size: 44, weight: .bold, design: .serif))
                .foregroundStyle(LumaTheme.ink)

            Text("Catat penjualan dan stok toko dalam satu aplikasi.")
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))

            Spacer(minLength: 0)

            VStack(spacing: 12) {
                Button(action: onStart) {
                    Text("Mulai")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("welcome-start")

                Button(action: {}) {
                    Text("Pulihkan cadangan")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.bordered)
                .tint(LumaTheme.forest)
                .disabled(true)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(LumaTheme.paper.ignoresSafeArea())
    }
}
