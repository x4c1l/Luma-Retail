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
                if let printerManager = session.printerManager {
                    content(session)
                        .environmentObject(printerManager)
                } else {
                    content(session)
                }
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
            // No autofocus: the gallery capture must not raise the software
            // keyboard, whose first-run QuickPath panel covers the form.
            ShopProfileStepView(session: session, autoFocusNameField: false)

        case .onboardingStep:
            InitialSettingsStepView(session: session)

        case .d03:
            InitialSettingsStepView(session: session)

        case .d03Keyboard:
            // PPN ON with the tariff field focused: captures the keyboard-up
            // state. The pinned footer is hidden while the field is focused so
            // the keyboard toolbar never overlaps the CTA.
            InitialSettingsStepView(session: session, autoFocusRateField: true)

        case .d04, .d04Empty, .d04FirstSale, .d04Healthy:
            tabShell(session, tab: .home)

        case .d05:
            // D05 is pushed inside Home's NavigationStack so the floating capsule
            // tab bar remains visible per Stitch (`d05_peringatan_stok_minus`),
            // backed by two negative-stock products seeded below.
            tabShell(session, tab: .home, showStockAlerts: true)

        case .d06:
            tabShell(session, tab: .products)

        case .d07:
            if let catalog = session.catalog, let scanner = session.scanner {
                ProductFormView(
                    catalog: catalog,
                    product: nil,
                    scanner: scanner,
                    prefillBarcode: "8998866200014",
                    prefillName: "Mi Goreng",
                    prefillPriceText: "3.500",
                    prefillUnitLabel: "bungkus"
                ) { _ in }
            }

        case .d08:
            if let product = harness.batch2Product {
                tabShell(session, tab: .products, initialProductID: product.id)
            }

        case .d09:
            if let catalog = session.catalog, let product = harness.batch2Product {
                UnitFormView(
                    catalog: catalog,
                    product: product,
                    unit: nil,
                    prefillLabel: "Dus",
                    prefillFactorText: "40",
                    prefillPriceText: "132.000"
                ) { _ in }
            }

        case .d10:
            if let catalog = session.catalog, let product = harness.batch2Product {
                StockReceiptView(
                    catalog: catalog,
                    product: product,
                    units: harness.batch2Units,
                    initialUnitID: harness.batch2AltUnitID,
                    initialQuantityText: "1",
                    initialCostText: "118.000",
                    initialSupplierText: "Agen Sumber Jaya"
                ) { _ in }
            }

        case .d11:
            if let catalog = session.catalog, let product = harness.batch2Product {
                StockCountView(
                    catalog: catalog,
                    product: product,
                    initialCountedText: "66",
                    initialReasonChip: "Rusak"
                ) {}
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

        case .d18:
            if let saleDetail = harness.saleDetail {
                SaleDetailView(model: saleDetail, onDone: {})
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

        case .d21:
            if let cart = session.cart,
               let salesHistory = session.salesHistory,
               let catalog = session.catalog,
               let scanner = session.scanner {
                PeriodPickerScreenshotHost(
                    cart: cart,
                    sales: salesHistory,
                    catalog: catalog,
                    scanner: scanner
                )
            }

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
                    exportedAt: Date(timeIntervalSince1970: 1_796_263_200),
                    formatVersion: BackupEnvelope.currentFormatVersion,
                    schemaVersion: 9,
                    productCount: 12,
                    saleCount: 8,
                    stockMovementCount: 24,
                    stagedDatabaseURL: URL(fileURLWithPath: "/tmp/screenshot-staged.sqlite"),
                    stagingDirectoryURL: URL(fileURLWithPath: "/tmp/screenshot-staged")
                ),
                filename: "luma-cadangan.lumabackup",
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
    private func tabShell(
        _ session: AppSession,
        tab: RootTab,
        showStockAlerts: Bool = false,
        initialProductID: UUID? = nil
    ) -> some View {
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
                initialTab: tab,
                initialShowStockAlerts: showStockAlerts,
                initialProductID: initialProductID,
                timeZoneIdentifier: "Asia/Jakarta"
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
    /// The seeded paid sale, so D17 and D18 show a real transaction.
    @Published private(set) var sale: Sale?
    /// Preloaded D18 model so `SaleDetailView` renders its first frame without a loading spinner.
    @Published private(set) var saleDetail: SaleDetailModel?
    /// Batch 2 seeded product (`Mi Goreng`) and its units for D08–D11 captures.
    @Published private(set) var batch2Product: Product?
    @Published private(set) var batch2Units: [ProductUnit] = []
    @Published private(set) var batch2AltUnitID: UUID?

    private var isPreparing = false

    func prepare(_ screen: ScreenshotScreen) async {
        guard !isPreparing, !isReady else { return }
        isPreparing = true
        defer { isPreparing = false }

        do {
            let store = try Self.openSeedDatabase()
            let isBatch2Screen: Bool
            switch screen {
            case .d04Empty:
                isBatch2Screen = false
                try await Self.seedShopOnly(store: store)
            case .d04FirstSale:
                isBatch2Screen = false
                try await Self.seedShopOnly(store: store)
                _ = try await Self.seedCatalog(store: store)
            case .d04Healthy:
                isBatch2Screen = false
                sale = try await Self.seed(store: store, negativeStockForAlerts: false)
            case .d06, .d07, .d08, .d09, .d10, .d11:
                isBatch2Screen = true
                let seeded = try await Self.seedBatch2(
                    store: store,
                    includeExtraReceiptForCount: screen == .d11
                )
                batch2Product = seeded.product
                batch2Units = seeded.units
                batch2AltUnitID = seeded.altUnitID
            default:
                isBatch2Screen = false
                sale = try await Self.seed(store: store, negativeStockForAlerts: true)
            }

            let session = AppSession(store: store)
            session.draft = OnboardingDraft(
                step: screen == .onboardingShop ? .shopProfile : .initialSettings
            )
            // Stitch `d03_pengaturan_awal` hides `#ppn-rate-box` with "Tidak pakai"
            // selected (PPN OFF), which is captured by `onboarding-step`.
            // `D03` switches PPN ON at 11% so the conditional tariff box state
            // is also covered in the screenshot gallery. `D03-keyboard` uses
            // the same PPN ON state with the tariff field focused.
            if screen == .d03 || screen == .d03Keyboard {
                session.draft.ppnEnabled = true
                session.draft.ppnRateBasisPoints = 1_100
            }
            // The tab screens show the shop name as their title. It comes from
            // the draft because the harness renders them without a full load.
            if screen != .onboardingShop && screen != .onboardingStep && screen != .d03 && screen != .d03Keyboard {
                session.draft.shopName = isBatch2Screen ? "Toko Sinar Pagi" : "Luma"
            }

            if screen == .d19, let existingShop = try await store.loadShop() {
                try await store.saveShop(
                    Shop(
                        id: existingShop.id,
                        name: existingShop.name,
                        phone: existingShop.phone,
                        timeZoneIdentifier: existingShop.timeZoneIdentifier,
                        ppnEnabled: existingShop.ppnEnabled,
                        ppnRateBasisPoints: existingShop.ppnRateBasisPoints,
                        receiptHeader: "Jl. Melati No. 12, Pasar Baru",
                        receiptFooter: "Terima kasih sudah belanja!",
                        createdAt: existingShop.createdAt,
                        updatedAt: existingShop.updatedAt
                    )
                )
            }

            await session.catalog?.refresh()
            await session.catalog?.loadHomeCatalogStatus()
            await session.cart?.load()
            await session.salesHistory?.load()
            await session.stockAlerts?.load()
            await session.shopSettings?.load()
            await session.shopProfile?.load()
            await session.receiptTemplate?.load()
            await session.backupRestore?.refreshLocalDataSummary()

            if let seededSale = sale {
                let detail = SaleDetailModel(store: store, saleID: seededSale.id)
                await detail.load()
                saleDetail = detail
            }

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

    /// Fixed shop, active catalog (optionally with two negative-stock alert products
    /// for D04/D05 when `negativeStockForAlerts` is true, or all healthy balances for
    /// `D04-healthy`), two paid sales (cash + QRIS) for D04/D17/D20, and a two-line
    /// open cart for D14/D16.
    private static func seed(store: LumaStore, negativeStockForAlerts: Bool = true) async throws -> Sale {
        try await seedShopOnly(store: store)
        let (coffee, sugar) = try await seedCatalog(store: store)
        let eggsOpening: Int64 = negativeStockForAlerts ? 1_000 : 10_000
        let oilOpening: Int64 = negativeStockForAlerts ? 1_000 : 12_000
        let eggs = try await store.createProduct(
            ProductDraft(
                name: "Telur Ayam",
                baseUnitLabel: "kg",
                sellingPriceRupiah: 28_000,
                barcode: "8990004",
                openingQuantity: Quantity(thousandths: eggsOpening),
                openingCostRupiah: 22_000
            )
        )
        let oil = try await store.createProduct(
            ProductDraft(
                name: "Minyak Goreng 1L",
                baseUnitLabel: "botol",
                sellingPriceRupiah: 18_500,
                barcode: "8990005",
                openingQuantity: Quantity(thousandths: oilOpening),
                openingCostRupiah: 15_000
            )
        )

        // Paid sale 1 (Cash): 1 kg gula + 2 bungkus kopi.
        _ = try await store.addToCart(productID: sugar.id, quantityThousandths: 1_000)
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 2_000)
        let sale = try await store.checkout(
            CheckoutRequest(
                checkoutID: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                method: .cash
            )
        )

        // Paid sale 2 (QRIS): drives Telur Ayam to -2 kg and Minyak Goreng 1L to -1 botol
        // so both D04 warning banner and D05 alert list show real negative balances.
        _ = try await store.addToCart(productID: eggs.id, quantityThousandths: 3_000)
        _ = try await store.addToCart(productID: oil.id, quantityThousandths: 2_000)
        _ = try await store.checkout(
            CheckoutRequest(
                checkoutID: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
                method: .qris,
                confirmedAt: Date()
            )
        )

        // Open cart for D14/D16 screenshots: 2 bungkus kopi + 0,5 kg gula.
        _ = try await store.addToCart(productID: coffee.id, quantityThousandths: 2_000)
        _ = try await store.addToCart(productID: sugar.id, quantityThousandths: 500)

        return sale
    }

    /// Equivalent upfront seed for Batch 2 (D06–D11) matching Stitch sample catalog
    /// (`Toko Sinar Pagi`, 6 products: 5 active, 2 negative stock, 1 archived, `Mi Goreng`
    /// with `1 dus = 40 bungkus` and realistic stock movements).
    private static func seedBatch2(
        store: LumaStore,
        includeExtraReceiptForCount: Bool
    ) async throws -> (product: Product, units: [ProductUnit], altUnitID: UUID?) {
        try await store.saveShop(
            Shop(
                name: "Toko Sinar Pagi",
                timeZoneIdentifier: "Asia/Jakarta",
                ppnEnabled: false,
                ppnRateBasisPoints: 0
            )
        )

        let miGoreng = try await store.createProduct(
            ProductDraft(
                name: "Mi Goreng",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 3_500,
                barcode: "8998866200014",
                openingQuantity: nil,
                openingCostRupiah: nil,
                lastCostRupiah: 2_950,
                costSource: .manual
            )
        )
        let dusUnit = try await store.createUnit(
            UnitDraft(
                productID: miGoreng.id,
                label: "dus",
                factor: Quantity(thousandths: 40_000),
                sellingPriceRupiah: 132_000
            )
        )
        _ = try await store.receiveStock(
            StockReceiptRequest(
                productID: miGoreng.id,
                unitID: dusUnit.id,
                quantityThousandths: 1_000,
                costPerUnitRupiah: 118_000,
                supplier: "Agen Sumber Jaya"
            )
        )
        _ = try await store.addToCart(productID: miGoreng.id, quantityThousandths: 11_000)
        _ = try await store.checkout(
            CheckoutRequest(
                checkoutID: UUID(uuidString: "00000000-0000-4000-8000-000000000011")!,
                method: .cash
            )
        )
        _ = try await store.correctStockCount(
            StockCountRequest(
                productID: miGoreng.id,
                countedThousandths: 28_000,
                reason: "Rusak",
                expectedThousandths: 29_000
            )
        )
        if includeExtraReceiptForCount {
            _ = try await store.receiveStock(
                StockReceiptRequest(
                    productID: miGoreng.id,
                    unitID: dusUnit.id,
                    quantityThousandths: 1_000,
                    costPerUnitRupiah: 118_000,
                    supplier: "Agen Sumber Jaya"
                )
            )
        }

        let beras = try await store.createProduct(
            ProductDraft(
                name: "Beras 0,5 kg",
                baseUnitLabel: "kg",
                baseIncrement: Quantity(thousandths: 500),
                sellingPriceRupiah: 7_500,
                barcode: "8990011223344",
                openingQuantity: Quantity(thousandths: 14_000),
                openingCostRupiah: 6_500
            )
        )
        _ = try await store.createUnit(
            UnitDraft(
                productID: beras.id,
                label: "karung",
                factor: Quantity(thousandths: 25_000),
                sellingPriceRupiah: 360_000
            )
        )

        _ = try await store.createProduct(
            ProductDraft(
                name: "Gula 1 kg",
                baseUnitLabel: "bungkus",
                sellingPriceRupiah: 16_000,
                openingQuantity: Quantity(thousandths: 19_000),
                openingCostRupiah: 14_000
            )
        )

        let telur = try await store.createProduct(
            ProductDraft(
                name: "Telur Ayam",
                baseUnitLabel: "kg",
                sellingPriceRupiah: 28_000,
                openingQuantity: Quantity(thousandths: 1_000),
                openingCostRupiah: 22_000
            )
        )
        let minyak = try await store.createProduct(
            ProductDraft(
                name: "Minyak Goreng 1L",
                baseUnitLabel: "botol",
                sellingPriceRupiah: 18_500,
                openingQuantity: Quantity(thousandths: 1_000),
                openingCostRupiah: 15_000
            )
        )
        _ = try await store.addToCart(productID: telur.id, quantityThousandths: 3_000)
        _ = try await store.addToCart(productID: minyak.id, quantityThousandths: 2_000)
        _ = try await store.checkout(
            CheckoutRequest(
                checkoutID: UUID(uuidString: "00000000-0000-4000-8000-000000000012")!,
                method: .cash
            )
        )

        let teh = try await store.createProduct(
            ProductDraft(
                name: "Teh Celup Kotak",
                baseUnitLabel: "kotak",
                sellingPriceRupiah: 6_500,
                openingQuantity: nil
            )
        )
        try await store.archiveProduct(id: teh.id)

        guard let refreshedMi = try await store.product(id: miGoreng.id) else {
            throw StoreError.productNotFound
        }
        let units = try await store.units(productID: miGoreng.id).filter(\.isActive)
        // Put alternative unit first on D10 so the screen previews `Dus (40 bungkus)` selected.
        let orderedUnits = units.sorted { lhs, rhs in
            if lhs.isBase != rhs.isBase { return !lhs.isBase }
            return lhs.label < rhs.label
        }
        return (refreshedMi, orderedUnits, dusUnit.id)
    }
}

/// Presents the unmodified production D21 `PeriodPickerSheet` over `SalesView`
/// so the CI screenshot gallery captures the active period-picker sheet state.
@MainActor
private struct PeriodPickerScreenshotHost: View {
    let cart: CartModel
    @ObservedObject var sales: SalesHistoryModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore
    @State private var isPresented = false

    var body: some View {
        SalesView(cart: cart, sales: sales, catalog: catalog, scanner: scanner)
            .task {
                isPresented = true
            }
            .sheet(isPresented: $isPresented) {
                PeriodPickerSheet(
                    selected: sales.period,
                    subtitleProvider: { sales.periodOptionSubtitle($0) }
                ) { option in
                    sales.selectPeriod(option)
                }
            }
    }
}
#endif
