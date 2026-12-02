#if DEBUG
import SwiftUI
import LumaStore

/// Renders one screen on deterministic seed data for the CI screenshot run.
///
/// Everything here is DEBUG only and only reachable through `-lumaScreenshot`.
/// The seed lives in a throwaway database under Application Support, never the
/// owner's `luma.sqlite`, and is recreated on every launch so two runs compare
/// the same numbers.
@MainActor
struct ScreenshotHostView: View {
    let screen: ScreenshotScreen
    @StateObject private var harness = ScreenshotHarness()

    var body: some View {
        Group {
            if harness.isReady, let session = harness.session {
                content(session)
            } else if let failure = harness.failure {
                Text(failure)
                    .font(LumaTheme.body)
                    .foregroundStyle(LumaTheme.ink)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(LumaTheme.paper.ignoresSafeArea())
            } else {
                ProgressView("Menyiapkan layar…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LumaTheme.paper.ignoresSafeArea())
            }
        }
        .task { await harness.prepare(screen) }
    }

    @ViewBuilder
    private func content(_ session: AppSession) -> some View {
        switch screen {
        case .welcome:
            if let backupRestore = session.backupRestore {
                WelcomeView(onStart: {}, backupRestore: backupRestore)
            }

        case .onboardingShop:
            ShopProfileStepView(session: session)

        case .onboardingStep:
            InitialSettingsStepView(session: session)

        case .d03:
            InitialSettingsStepView(session: session)

        case .d04, .d04Empty, .d04FirstSale:
            tabShell(session, tab: .home)

        case .d05:
            // The seeded shop has no negative balance, so this shot proves the
            // "Stok terkendali" state; the alert list needs a negative fixture
            // and is captured in the runtime pass.
            if let alerts = session.stockAlerts,
               let catalog = session.catalog,
               let scanner = session.scanner {
                StockAlertsView(alerts: alerts, catalog: catalog, scanner: scanner)
            }

        case .d06:
            tabShell(session, tab: .products)

        case .d07:
            if let catalog = session.catalog, let scanner = session.scanner {
                ProductFormView(catalog: catalog, product: nil, scanner: scanner) { _ in }
            }

        case .d12:
            if let scanner = session.scanner, let cart = session.cart {
                ScanView(
                    store: scanner,
                    mode: .sale,
                    cart: cart,
                    onAddProduct: { _ in },
                    onOpenProduct: { _ in },
                    onCaptured: { _ in },
                    onOpenCart: {}
                )
            }

        case .d14:
            cartScreen(session)

        case .d15:
            // CartView opens the discount sheet itself when the code is D15.
            cartScreen(session)

        case .d16:
            if let cart = session.cart {
                PaymentView(cart: cart)
            }

        case .d17:
            if let cart = session.cart,
               let sale = harness.sale,
               let printerManager = session.printerManager {
                ReceiptView(model: cart.receiptModel(for: sale), onDone: {})
                    .environmentObject(printerManager)
            }

        case .d19:
            if let receiptTemplate = session.receiptTemplate,
               let printerManager = session.printerManager {
                NavigationStack {
                    ReceiptTemplateSettingsView(model: receiptTemplate)
                        .environmentObject(printerManager)
                }
            }

        case .d20:
            tabShell(session, tab: .sales)

        case .d22:
            tabShell(session, tab: .settings)

        case .d23:
            if let printerManager = session.printerManager,
               let receiptTemplate = session.receiptTemplate {
                NavigationStack {
                    PrinterSettingsView(
                        model: printerManager,
                        shopName: session.storeName,
                        headerText: receiptTemplate.trimmedHeader,
                        footerText: receiptTemplate.trimmedFooter,
                        sample: receiptTemplate.sampleReceipt
                    )
                }
            }

        case .d24:
            if let backupRestore = session.backupRestore {
                NavigationStack {
                    BackupSettingsView(model: backupRestore)
                }
            }

        case .d25:
            RestoreReviewSheet(
                preview: StagedBackupPreview(
                    shopName: session.storeName,
                    exportedAt: Date(),
                    formatVersion: BackupEnvelope.currentFormatVersion,
                    schemaVersion: 9,
                    productCount: 12,
                    saleCount: 8,
                    stockMovementCount: 24,
                    stagedDatabaseURL: URL(fileURLWithPath: "/tmp/screenshot-staged.sqlite"),
                    stagingDirectoryURL: URL(fileURLWithPath: "/tmp/screenshot-staged")
                ),
                hasExistingShop: true,
                isRestoring: false,
                onConfirm: {},
                onCancel: {}
            )
        }
    }

    @ViewBuilder
    private func cartScreen(_ session: AppSession) -> some View {
        if let cart = session.cart, let catalog = session.catalog, let scanner = session.scanner {
            CartView(model: cart, catalog: catalog, scanner: scanner)
        }
    }

    @ViewBuilder
    private func tabShell(_ session: AppSession, tab: RootTab) -> some View {
        if let catalog = session.catalog,
           let cart = session.cart,
           let salesHistory = session.salesHistory,
           let stockAlerts = session.stockAlerts,
           let scanner = session.scanner,
           let shopSettings = session.shopSettings,
           let shopProfile = session.shopProfile,
           let receiptTemplate = session.receiptTemplate,
           let printerManager = session.printerManager,
           let backupRestore = session.backupRestore {
            RootTabView(
                storeName: session.storeName,
                catalog: catalog,
                cart: cart,
                salesHistory: salesHistory,
                stockAlerts: stockAlerts,
                scanner: scanner,
                shopSettings: shopSettings,
                shopProfile: shopProfile,
                receiptTemplate: receiptTemplate,
                printerManager: printerManager,
                backupRestore: backupRestore,
                initialTab: tab
            )
        }
    }

    private func unavailable(code: String, reason: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(code) belum bisa diambil")
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)
            Text(reason)
                .font(LumaTheme.body)
                .foregroundStyle(LumaTheme.ink.opacity(0.75))
            Text("Screenshot ini bukan layar produk. Jangan dibandingkan dengan reference.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.amber)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LumaTheme.paper.ignoresSafeArea())
    }
}

/// Opens the throwaway database, seeds it, and holds the models the screens
/// share. One instance per launch.
@MainActor
final class ScreenshotHarness: ObservableObject {
    @Published private(set) var isReady = false
    @Published private(set) var failure: String?
    @Published private(set) var session: AppSession?
    /// The seeded paid sale, so D17 has a real receipt instead of an empty one.
    @Published private(set) var sale: Sale?

    private var isPreparing = false

    func prepare(_ screen: ScreenshotScreen) async {
        guard !isPreparing, !isReady else { return }
        isPreparing = true
        defer { isPreparing = false }

        do {
            let store = try Self.openSeedDatabase()
            switch screen {
            case .d04Empty:
                try await Self.seedShopOnly(store: store)
            case .d04FirstSale:
                try await Self.seedShopOnly(store: store)
                _ = try await Self.seedCatalog(store: store)
            default:
                sale = try await Self.seed(store: store)
            }

            let session = AppSession(store: store)
            session.draft = OnboardingDraft(
                step: screen == .onboardingShop ? .shopProfile : .initialSettings
            )
            // D03 is the same initial-settings screen with PPN switched on, so
            // the rate field the reference shows is visible. The rate is the
            // seeded 11%, which the view copies into its field on appear.
            if screen == .d03 {
                session.draft.ppnEnabled = true
                session.draft.ppnRateBasisPoints = 1_100
            }
            // The tab screens show the shop name as their title. It comes from
            // the draft because the harness renders them without a full load.
            if screen != .onboardingShop && screen != .onboardingStep {
                session.draft.shopName = "Luma"
            }

            await session.catalog?.refresh()
            await session.catalog?.loadHomeCatalogStatus()
            await session.cart?.load()
            await session.salesHistory?.load()
            await session.stockAlerts?.load()
            await session.shopSettings?.load()

            self.session = session
            isReady = true
        } catch {
            failure = "Data contoh gagal disiapkan: \(error)"
        }
    }

    // MARK: - Database

    /// A fresh database per launch inside the simulator's Application Support.
    ///
    /// Deleting the folder first is what makes the seed deterministic: no row
    /// from an earlier capture can leak into the next one. The owner's
    /// `luma.sqlite` is never touched.
    private static func openSeedDatabase() throws -> LumaStore {
        let fileManager = FileManager.default
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("LumaScreenshots", isDirectory: true)
        if fileManager.fileExists(atPath: directory.path) {
            try? fileManager.removeItem(at: directory)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return try LumaStore(databaseURL: directory.appendingPathComponent("luma.sqlite"))
    }

    // MARK: - Seed

    private static func seedShopOnly(store: LumaStore) async throws {
        try await store.saveShop(
            Shop(
                name: "Luma",
                timeZoneIdentifier: "Asia/Jakarta",
                ppnEnabled: true,
                ppnRateBasisPoints: 1_100
            )
        )
    }

    private static func seedCatalog(store: LumaStore) async throws -> (coffee: Product, sugar: Product) {
        let coffee = try await store.createProduct(
            ProductDraft(
                name: "Kopi Bubuk",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 2_000,
                barcode: "8990001",
                openingQuantity: Quantity(thousandths: 100_000),
                openingCostRupiah: 1_000
            )
        )
        let sugar = try await store.createProduct(
            ProductDraft(
                name: "Gula Pasir",
                baseUnitLabel: "kg",
                baseIncrement: Quantity(thousandths: 500),
                sellingPriceRupiah: 10_000,
                barcode: "8990002",
                openingQuantity: Quantity(thousandths: 5_000),
                openingCostRupiah: 5_000
            )
        )
        _ = try await store.createProduct(
            ProductDraft(
                name: "Teh Celup",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 3_000,
                barcode: "8990003",
                openingQuantity: Quantity(thousandths: 60_000),
                openingCostRupiah: 1_500
            )
        )
        return (coffee, sugar)
    }

    /// Fixed shop, three fixed products, one paid sale and a two-line cart.
    ///
    /// Names, prices, opening stock, costs and cart quantities are constants so
    /// two runs differ only in the sale timestamp, which the store stamps from
    /// the clock. The sale is what D17 and D20 need; the cart is what D14 and
    /// D16 need at the same time. Each product carries a cost so D04 and D20
    /// show a real estimated gross profit instead of the "no cost" state.
    private static func seed(store: LumaStore) async throws -> Sale {
        try await seedShopOnly(store: store)
        let (coffee, sugar) = try await seedCatalog(store: store)

        // The paid sale first: 1 kg gula plus 2 bungkus kopi, cash.
        _ = try await store.addToCart(productID: sugar.id, quantityThousandths: 1_000)
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 2_000)
        let sale = try await store.checkout(
            CheckoutRequest(
                checkoutID: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                method: .cash
            )
        )

        // Then the open cart the screenshots show: 2 bungkus kopi and 0,5 kg
        // gula, so D14 has two lines and one fractional quantity.
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 2_000)
        _ = try await store.addToCart(productID: sugar.id, quantityThousandths: 500)

        return sale
    }
}
#endif
