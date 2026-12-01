import SwiftUI

@main
struct LumaRetailApp: App {
    @StateObject private var session: AppSession

    init() {
        _session = StateObject(wrappedValue: AppSession.makeDefault())
    }

    var body: some Scene {
        WindowGroup {
            RootView(session: session)
        }
    }
}

/// Applies the launch state: loading, onboarding, the tab shell, or a storage
/// failure. Recovery actions arrive in the dedicated recovery story.
struct RootView: View {
    @ObservedObject var session: AppSession
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch session.screen {
            case .loading:
                ProgressView("Menyiapkan Luma…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LumaTheme.paper.ignoresSafeArea())

            case .welcome:
                WelcomeView(onStart: { session.beginOnboarding() })

            case .shopProfile:
                ShopProfileStepView(session: session)

            case .initialSettings:
                InitialSettingsStepView(session: session)

            case .ready:
                if let catalog = session.catalog,
                   let cart = session.cart,
                   let salesHistory = session.salesHistory,
                   let scanner = session.scanner,
                   let shopSettings = session.shopSettings {
                    RootTabView(
                        storeName: session.storeName,
                        catalog: catalog,
                        cart: cart,
                        salesHistory: salesHistory,
                        scanner: scanner,
                        shopSettings: shopSettings
                    )
                } else {
                    StorageFailureView(message: "Penyimpanan lokal tidak tersedia.")
                }

            case .failed:
                StorageFailureView(message: session.errorMessage ?? "Penyimpanan lokal tidak bisa dibuka.")
            }
        }
        .task { await session.load() }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase != .active else { return }
            Task { await session.persistDraft() }
        }
    }
}

/// Shown when the database cannot be opened. Restore access is tracked by the
/// recovery story; this screen only explains the state.
struct StorageFailureView: View {
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Penyimpanan tidak tersedia")
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)

            Text(message)
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))

            Text("Tutup lalu buka ulang aplikasi. Pemulihan cadangan tersedia di pembaruan berikutnya.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LumaTheme.paper.ignoresSafeArea())
    }
}
