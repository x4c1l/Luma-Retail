import SwiftUI
import LumaDomain
import LumaStore

/// D04 · Beranda (Glacier Blue): store header + cart pill, three shop readiness
/// states (`needsFirstProduct`, `readyForFirstSale`, `activeShop`), Hero Omzet
/// card, Stock Alert banner, 4-column quick actions, 2-column Jual Cepat tiles
/// with live toast, and Aktivitas terbaru (RPT-01/02, STK-04).
struct HomeView: View {
    let storeName: String
    @ObservedObject var cart: CartModel
    @ObservedObject var sales: SalesHistoryModel
    @ObservedObject var alerts: StockAlertModel
    @ObservedObject var catalog: ProductCatalogModel
    let scanner: any BarcodeStore
    let timeZoneIdentifier: String?

    /// How many of the newest transactions Beranda lists. Penjualan has the full history.
    private let activityLimit = 5

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showCart = false
    @State private var showScan = false
    @State private var showCreateProduct = false
    @State private var showStockAlerts: Bool
    /// Live feedback toast shown briefly after quick-adding a product from Jual Cepat.
    @State private var quickToastMessage: String?
    /// Barcode typed or scanned for a product that does not exist yet.
    @State private var pendingBarcode: String?
    /// True when the cashier asks to jump from D12 straight to D14.
    @State private var pendingOpenCart = false
    /// A recent transaction opened as its D17 receipt.
    @State private var selectedSale: SaleSummary?

    init(
        storeName: String,
        cart: CartModel,
        sales: SalesHistoryModel,
        alerts: StockAlertModel,
        catalog: ProductCatalogModel,
        scanner: any BarcodeStore,
        initialShowStockAlerts: Bool = false,
        timeZoneIdentifier: String? = nil
    ) {
        self.storeName = storeName
        self.cart = cart
        self.sales = sales
        self.alerts = alerts
        self.catalog = catalog
        self.scanner = scanner
        self.timeZoneIdentifier = timeZoneIdentifier
        _showStockAlerts = State(initialValue: initialShowStockAlerts)
    }

    private var journeyStage: HomeJourneyBoard.Stage {
        HomeJourneyBoard.resolve(
            catalog: catalog.homeCatalogStatus,
            sales: sales.homeSalesStatus
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    topBar

                    stageContent
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, 0)
                .padding(.bottom, 88)
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { productID in
                ProductDetailView(
                    catalog: catalog,
                    productID: productID,
                    scanner: scanner,
                    onChanged: {
                        Task { await refreshHome() }
                    }
                )
            }
            .refreshable { await refreshHome() }
            .onAppear {
                // A sale, void, product creation/archive, or stock write can
                // happen on another tab, so Beranda refreshes its own state
                // every time it comes back.
                Task { await refreshHome() }
            }
            .sheet(isPresented: $showCart, onDismiss: {
                quickToastMessage = nil
                Task { await refreshHome() }
            }) {
                CartView(model: cart, catalog: catalog, scanner: scanner)
            }
            .sheet(isPresented: $showScan, onDismiss: handleScanDismiss) {
                ScanView(
                    store: scanner,
                    mode: .sale,
                    cart: cart,
                    onAddProduct: { code in
                        pendingBarcode = code
                        showScan = false
                    },
                    onOpenProduct: { _ in },
                    onCaptured: { _ in },
                    onOpenCart: {
                        pendingOpenCart = true
                        showScan = false
                    }
                )
            }
            .sheet(isPresented: $showCreateProduct, onDismiss: { pendingBarcode = nil }) {
                ProductFormView(
                    catalog: catalog,
                    product: nil,
                    scanner: scanner,
                    prefillBarcode: pendingBarcode
                ) { _ in
                    pendingBarcode = nil
                    Task {
                        await cart.load()
                        await catalog.refresh()
                        await refreshHome()
                    }
                }
            }
            .navigationDestination(isPresented: $showStockAlerts) {
                StockAlertsView(alerts: alerts, catalog: catalog, scanner: scanner)
            }
            .onChange(of: showStockAlerts) { _, isPresented in
                if !isPresented {
                    Task { await refreshHome() }
                }
            }
            .sheet(item: $selectedSale, onDismiss: {
                Task { await refreshHome() }
            }) { summary in
                ReceiptView(
                    model: sales.receiptModel(for: summary),
                    onDone: { selectedSale = nil }
                )
            }
        }
    }

    // MARK: - Top Header (`d04_beranda/code.html:108-125`)

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "storefront")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(LumaTheme.onPrimary)
                    .frame(width: 40, height: 40)
                    .background(LumaTheme.primary, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                    .accessibilityHidden(true)

                Text(storeName)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
            }

            Spacer(minLength: 8)

            Button {
                showCart = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bag")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(LumaTheme.primary)
                    Text("\(cart.lines.count)")
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .monospacedDigit()
                }
                .padding(.horizontal, 14)
                .frame(minHeight: LumaTheme.minimumHitTarget)
                .background(
                    Capsule()
                        .fill(LumaTheme.surface)
                        .shadow(color: LumaTheme.navyInk.opacity(0.06), radius: 6, x: 0, y: 2)
                )
                .overlay(Capsule().stroke(LumaTheme.outlineVariant, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Keranjang, \(cart.lines.count) baris")
            .accessibilityIdentifier("home-cart-pill")
        }
    }

    // MARK: - Stage Resolution (`HomeJourneyBoard`)

    @ViewBuilder
    private var stageContent: some View {
        switch journeyStage {
        case .checking:
            HStack(spacing: 10) {
                ProgressView()
                    .tint(LumaTheme.primary)
                Text("Memeriksa kesiapan toko…")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget, alignment: .leading)
            .padding(LumaTheme.gutterMD)
            .glacierCard(radius: LumaTheme.radiusXL)
            .accessibilityIdentifier("home-readiness-loading")

        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.warning)
                    .accessibilityIdentifier("home-readiness-error")

                Button("Coba lagi") {
                    Task { await refreshHome() }
                }
                .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
                .accessibilityIdentifier("home-readiness-retry")
            }
            .padding(LumaTheme.gutterMD)
            .glacierCard(
                background: LumaTheme.warningContainer,
                borderColor: LumaTheme.warning.opacity(0.25),
                radius: LumaTheme.radiusXL
            )

        case .needsFirstProduct(let archivedCount):
            emptyCatalogCard(archivedCount: archivedCount)

        case .readyForFirstSale(let activeCount):
            VStack(alignment: .leading, spacing: 20) {
                firstSaleHeroCard(activeCount: activeCount)
                stockAlertsBanner
            }

        case .activeShop:
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    heroOmzetCard
                    homeSummaryDetailsSection
                }
                stockAlertsBanner
                VStack(alignment: .leading, spacing: 2) {
                    activeQuickActions
                    quickSellSection
                }
                recentActivity
            }
        }
    }

    @ViewBuilder
    private var stockAlertsBanner: some View {
        if alerts.showsHomeAlertBanner {
            StockAlertSection(alerts: alerts) { showStockAlerts = true }
        }
    }

    // MARK: - State 3: Katalog Kosong (`d04_beranda/code.html:308-322`)

    private func emptyCatalogCard(archivedCount: Int) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "shippingbox")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(LumaTheme.primary)
                .frame(width: 56, height: 56)
                .background(LumaTheme.background, in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous))
                .accessibilityHidden(true)

            Text(archivedCount > 0 ? "Katalog aktif masih kosong" : "Belum ada produk")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .multilineTextAlignment(.center)

            Text(
                archivedCount > 0
                    ? "Ada \(archivedCount) produk di arsip dan belum ada produk aktif. Tambahkan produk baru atau pulihkan dari tab Produk."
                    : "Tambahkan barang pertama seperti Mi Goreng atau Beras agar bisa langsung dijual."
            )
            .font(LumaTheme.bodyMD)
            .foregroundStyle(LumaTheme.onSurfaceVariant)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                pendingBarcode = nil
                showCreateProduct = true
            } label: {
                Text("Tambah produk pertama")
            }
            .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: 48))
            .padding(.top, 4)
            .accessibilityIdentifier("home-add-product-primary")
        }
        .padding(LumaTheme.gutterLG)
        .frame(maxWidth: .infinity)
        .glacierCard(background: LumaTheme.surface, borderColor: LumaTheme.outlineVariant, radius: LumaTheme.radiusXL)
    }

    // MARK: - State 2: Siap Penjualan Pertama (`d04_beranda/code.html:290-306`)

    private func firstSaleHeroCard(activeCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "storefront")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(LumaTheme.onGlacierHighlight)
                .frame(width: 48, height: 48)
                .background(LumaTheme.glacierHighlight, in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Katalog siap dipakai")
                    .font(LumaTheme.headlineMD)
                    .foregroundStyle(LumaTheme.onPrimary)

                Text(
                    cart.lines.isEmpty
                        ? "Barang di \(storeName) sudah siap, tetapi belum ada transaksi hari ini."
                        : HomeJourneyBoard.firstSaleHelperText(
                            activeProductCount: activeCount,
                            cartLineCount: cart.lines.count
                        )
                )
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.primaryContainer)
                .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                showCart = true
            } label: {
                Text("Buat penjualan pertama")
            }
            .buttonStyle(
                GlacierPrimaryPillButtonStyle(
                    backgroundColor: LumaTheme.surface,
                    foregroundColor: LumaTheme.navyInk,
                    minHeight: 48
                )
            )
            .accessibilityIdentifier("home-first-sale")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.primary, in: RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
    }

    // MARK: - State 1: Hero Omzet Card (`d04_beranda/code.html:129-164`) & Rincian Bawah (`RPT-01/02`)

    private var heroOmzetCard: some View {
        ZStack(alignment: .topTrailing) {
            HeroStorefrontSilhouette()
                .frame(width: 108, height: 108)
                .opacity(0.22)
                .padding(.top, 6)
                .padding(.trailing, 8)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Hari ini")
                        .font(LumaTheme.headlineMD)
                        .foregroundStyle(LumaTheme.onPrimary)

                    if let day = sales.today {
                        Text(ProductFormat.heroDayText(day.businessDate))
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.primaryContainer)
                    }
                }

                if let day = sales.today {
                    let summary = HomeSummaryPresentation(day: day)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.heroNetPillTitle)
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 2)
                            .background(LumaTheme.onPrimary.opacity(0.15), in: Capsule())

                        Text(MoneyDisplay.rupiah(day.netSales))
                            .font(LumaTheme.displayLG)
                            .foregroundStyle(LumaTheme.onPrimary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .accessibilityIdentifier("summary-net")
                            .accessibilityLabel(summary.heroNetVoiceOverLabel)
                    }

                    HStack(spacing: 8) {
                        heroStatBox(
                            title: "Tunai",
                            value: MoneyDisplay.compactRupiah(day.cashTotal),
                            voiceOverLabel: summary.cashVoiceOverLabel,
                            id: "summary-cash"
                        )
                        heroStatBox(
                            title: "QRIS",
                            value: MoneyDisplay.compactRupiah(day.qrisTotal),
                            voiceOverLabel: summary.qrisVoiceOverLabel,
                            id: "summary-qris"
                        )
                        heroStatBox(
                            title: "Transaksi",
                            value: "\(day.saleCount)",
                            voiceOverLabel: summary.countVoiceOverLabel,
                            id: "summary-count"
                        )
                    }

                    if let todayError = sales.todayError {
                        heroErrorRow(message: todayError)
                    }
                } else if let todayError = sales.todayError {
                    heroErrorRow(message: todayError)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(LumaTheme.onPrimary)
                        Text("Memuat ringkasan…")
                            .font(LumaTheme.bodyMD)
                            .foregroundStyle(LumaTheme.primaryContainer)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(
            RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
                .fill(LumaTheme.primary)
                .shadow(color: LumaTheme.navyInk.opacity(0.08), radius: 10, x: 0, y: 4)
        )
        .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
    }

    private func heroStatBox(
        title: String,
        value: String,
        voiceOverLabel: String,
        id: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.primaryContainer)
            Text(value)
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityIdentifier(id)
                .accessibilityLabel(voiceOverLabel)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.onPrimary.opacity(0.15), in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
    }

    @ViewBuilder
    private var homeSummaryDetailsSection: some View {
        if let day = sales.today {
            let summary = HomeSummaryPresentation(day: day)
            if summary.showsDetailsCard {
                homeBusinessSummaryDetailsCard(summary)
            }
        }
    }

    private func homeBusinessSummaryDetailsCard(_ summary: HomeSummaryPresentation) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let taxNote = summary.taxDifference {
                HStack(spacing: 8) {
                    Text(taxNote.title)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)

                    Spacer(minLength: 4)

                    Text(taxNote.amountText)
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(taxNote.voiceOverText)
                .accessibilityIdentifier("summary-tax-note")

                Rectangle()
                    .fill(LumaTheme.outlineVariant)
                    .frame(height: 1)
            }

            HStack(spacing: 8) {
                Text(summary.profitTitle)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)

                Spacer(minLength: 4)

                Text(summary.profitAmountText)
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(summary.profitVoiceOverLabel)
            .accessibilityIdentifier("summary-profit")

            if let coverage = summary.profitCoverageText {
                Text(coverage)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("summary-profit-coverage")
            }

            if let note = summary.profitNoteText {
                Text(note)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(summary.isProfitNoteWarning ? LumaTheme.warning : LumaTheme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("summary-profit-note")
            }

            if let voidText = summary.voidSummaryText {
                Text(voidText)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onWarningContainer)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LumaTheme.warningContainer,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
                    )
                    .accessibilityIdentifier("summary-void")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
    }

    private func heroErrorRow(message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.warningContainer)
                .accessibilityIdentifier("summary-error")

            Button("Coba lagi") {
                Task { await sales.loadHome() }
            }
            .font(LumaTheme.labelMD)
            .foregroundStyle(LumaTheme.navyInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(LumaTheme.surface, in: Capsule())
            .accessibilityIdentifier("summary-retry")
        }
    }

    // MARK: - Quick Actions (`d04_beranda/code.html:180-209`)

    private var activeQuickActions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Aksi cepat")
                .font(LumaTheme.titleMD)
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 10) {
                quickActionTile(icon: "barcode.viewfinder", title: "Scan", id: "home-scan") {
                    showScan = true
                }

                quickActionTile(icon: "cart", title: "Keranjang", id: "home-quick-sale") {
                    showCart = true
                }

                quickActionTile(icon: "shippingbox", title: "Cek stok", id: "home-check-stock") {
                    showStockAlerts = true
                }

                if let latestSale = sales.summaries.first {
                    quickActionTile(icon: "doc.text", title: "Struk", id: "home-last-receipt") {
                        selectedSale = latestSale
                    }
                } else {
                    quickActionTile(icon: "plus", title: "Produk", id: "home-add-product") {
                        pendingBarcode = nil
                        showCreateProduct = true
                    }
                }
            }
        }
    }

    private func quickActionTile(icon: String, title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                // Stitch draws the tile glyph at 24 pt inside the 56 pt squircle.
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 56, height: 56)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: LumaTheme.outlineVariant,
                        radius: LumaTheme.radiusLG
                    )
                    .shadow(color: LumaTheme.navyInk.opacity(0.04), radius: 4, x: 0, y: 2)

                Text(title)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.navyInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: - Jual Cepat Tiles (`d04_beranda/code.html:212-253`)

    @ViewBuilder
    private var quickSellSection: some View {
        if !catalog.homeQuickProducts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .bottom, spacing: 8) {
                        Text("Jual Cepat")
                            .font(LumaTheme.titleMD)
                            .foregroundStyle(LumaTheme.navyInk)
                            .padding(.bottom, 6)
                            .accessibilityAddTraits(.isHeader)

                        Spacer(minLength: 8)

                        Button {
                            showCart = true
                        } label: {
                            Text("Buka keranjang")
                                .font(LumaTheme.labelMD)
                                .foregroundStyle(LumaTheme.primary)
                                .padding(.leading, 8)
                                .padding(.bottom, 7)
                                .frame(minHeight: LumaTheme.minimumHitTarget, alignment: .bottomTrailing)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("home-open-cart")
                    }

                    QuickSellGridLayout(
                        spacing: 10,
                        minTwoColumnWidth: 332,
                        forceSingleColumn: dynamicTypeSize.isAccessibilitySize || dynamicTypeSize >= .xxxLarge
                    ) {
                        ForEach(catalog.homeQuickProducts) { product in
                            quickSellTile(product)
                        }
                    }
                }

                if let quickToastMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(LumaTheme.primary)
                        Text(quickToastMessage)
                            .font(LumaTheme.labelMD)
                            .foregroundStyle(LumaTheme.onPrimaryContainer)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 8)
                        Button("Lihat") {
                            showCart = true
                        }
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.primary)
                        .underline()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(LumaTheme.primaryContainer, in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous))
                    .accessibilityIdentifier("home-quick-toast")
                }
            }
        }
    }

    private func quickSellTile(_ product: ProductSummary) -> some View {
        Button {
            Task {
                if let failure = await cart.addScan(product) {
                    quickToastMessage = failure
                } else {
                    quickToastMessage = "\(product.name) (+1) masuk keranjang"
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                QuickSellHeaderLayout(horizontalSpacing: 6, verticalSpacing: 4) {
                    Text(product.name)
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .multilineTextAlignment(.leading)

                    quickSellStockBadge(product)
                }

                Spacer(minLength: 6)

                HStack(spacing: 6) {
                    Text(MoneyDisplay.rupiah(product.sellingPrice))
                        .font(LumaTheme.headlineMD)
                        .foregroundStyle(LumaTheme.primary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)

                    Spacer(minLength: 0)

                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(LumaTheme.onPrimary)
                        .frame(width: 32, height: 32)
                        .background(LumaTheme.primary, in: Circle())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            .glacierCard(
                background: LumaTheme.surface,
                borderColor: LumaTheme.outlineVariant,
                radius: LumaTheme.radiusXL
            )
            .shadow(color: LumaTheme.navyInk.opacity(0.04), radius: 4, x: 0, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tambah \(product.name), \(MoneyDisplay.rupiah(product.sellingPrice))")
        .accessibilityIdentifier("home-quick-product-\(product.name)")
    }

    private func quickSellStockBadge(_ product: ProductSummary) -> some View {
        Text(ProductFormat.stock(product.balance, unit: product.baseUnitLabel))
            .font(LumaTheme.labelSM)
            .foregroundStyle(product.balance.isNegative ? LumaTheme.onWarningContainer : LumaTheme.primary)
            .monospacedDigit()
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                product.balance.isNegative ? LumaTheme.warningContainer : LumaTheme.background,
                in: RoundedRectangle(cornerRadius: LumaTheme.radiusSM, style: .continuous)
            )
    }

    // MARK: - Aktivitas Terbaru (`d04_beranda/code.html:255-287`)

    private var recentActivity: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Aktivitas terbaru")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                Text("Hari ini")
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.primary)
            }

            if let errorMessage = sales.errorMessage {
                VStack(alignment: .leading, spacing: 10) {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.bodyMD)
                        .foregroundStyle(LumaTheme.warning)
                    Button("Coba lagi") {
                        Task { await sales.loadRecent() }
                    }
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.primary)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
                    .accessibilityIdentifier("home-activity-retry")
                }
                .padding(LumaTheme.gutterMD)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glacierCard(radius: LumaTheme.radiusXL)
            } else if sales.summaries.isEmpty {
                Text(
                    sales.isLoading
                        ? "Memuat penjualan…"
                        : "Belum ada penjualan. Transaksi pertama akan muncul di sini."
                )
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .padding(LumaTheme.gutterMD)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glacierCard(radius: LumaTheme.radiusXL)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(sales.summaries.prefix(activityLimit).enumerated()), id: \.element.id) { index, summary in
                        if index > 0 {
                            Rectangle()
                                .fill(LumaTheme.outlineVariant)
                                .frame(height: 1)
                        }
                        Button { selectedSale = summary } label: {
                            activityRow(summary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("home-activity-row-\(summary.reference)")
                    }
                }
                .glacierCard(background: LumaTheme.surface, borderColor: LumaTheme.outlineVariant, radius: LumaTheme.radiusXL)
                .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
            }
        }
    }

    private func activityRow(_ summary: SaleSummary) -> some View {
        let isQris = summary.method == .qris
        let methodName = summary.method?.displayName ?? "Tanpa bayar"
        let timeText = ProductFormat.hourMinute(summary.occurredAt, timeZoneIdentifier: timeZoneIdentifier)
        let detailText: String = {
            if let itemSummary = summary.itemSummary, !itemSummary.isEmpty {
                return "\(timeText) · \(itemSummary)"
            }
            return timeText
        }()
        return HStack(spacing: 12) {
            Image(systemName: isQris ? "qrcode" : "banknote")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(LumaTheme.primary)
                .frame(width: 38, height: 38)
                .background(
                    isQris ? LumaTheme.primaryContainer.opacity(0.6) : LumaTheme.background,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("\(summary.reference) · \(methodName)")
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .monospacedDigit()
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(detailText)
                        .font(LumaTheme.bodyMD)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if summary.status == .voided {
                        Text("Batal")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onWarningContainer)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(LumaTheme.warningContainer, in: Capsule())
                    }
                }
            }

            Spacer(minLength: 8)

            Text(MoneyDisplay.rupiah(summary.total))
                .font(LumaTheme.titleMD)
                .foregroundStyle(LumaTheme.navyInk)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }

    // MARK: - Actions & Refresh

    private func refreshHome() async {
        await cart.load()
        await catalog.loadHomeCatalogStatus()
        await sales.loadHome()
        await alerts.load()
    }

    private func handleScanDismiss() {
        if pendingOpenCart {
            pendingOpenCart = false
            pendingBarcode = nil
            showCart = true
            return
        }
        guard pendingBarcode != nil else { return }
        showCreateProduct = true
    }
}

/// Decorative top-right storefront silhouette inside the Hero Omzet card (`d04_beranda/code.html:132-137`).
private struct HeroStorefrontSilhouette: View {
    var body: some View {
        Canvas { context, size in
            let sx = size.width / 120
            let sy = size.height / 120
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rx: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x * sx, y: y * sy, width: w * sx, height: h * sy), cornerRadius: rx * sx)
            }
            context.fill(rect(20, 42, 84, 62, 6), with: .color(LumaTheme.primaryContainer))
            var roof = Path()
            roof.move(to: CGPoint(x: 16 * sx, y: 42 * sy))
            roof.addLine(to: CGPoint(x: 24 * sx, y: 24 * sy))
            roof.addLine(to: CGPoint(x: 100 * sx, y: 24 * sy))
            roof.addLine(to: CGPoint(x: 108 * sx, y: 42 * sy))
            roof.closeSubpath()
            context.fill(roof, with: .color(LumaTheme.glacierHighlight))
            context.fill(rect(34, 62, 24, 42, 3), with: .color(LumaTheme.primary))
            context.fill(rect(66, 62, 26, 22, 3), with: .color(LumaTheme.background))
        }
    }
}

/// Two-column tactile POS grid at standard widths and Dynamic Type sizes
/// (matching Stitch `grid-cols-2 gap-2.5`), collapsing to a single full-width
/// vertical column on very narrow viewports or large Dynamic Type sizes.
private struct QuickSellGridLayout: Layout {
    var spacing: CGFloat = 10
    var minTwoColumnWidth: CGFloat = 332
    var forceSingleColumn: Bool = false

    private func columnCount(for width: CGFloat) -> Int {
        if forceSingleColumn || width < minTwoColumnWidth {
            return 1
        }
        return 2
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let totalWidth: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth > 0 {
            totalWidth = proposedWidth
        } else {
            totalWidth = 370
        }

        let columns = columnCount(for: totalWidth)
        let columnWidth = columns == 2
            ? max(0, (totalWidth - spacing) / 2)
            : totalWidth

        var totalHeight: CGFloat = 0
        var index = 0
        while index < subviews.count {
            if index > 0 {
                totalHeight += spacing
            }
            if columns == 2 && index + 1 < subviews.count {
                let left = subviews[index].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
                let right = subviews[index + 1].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
                totalHeight += max(left.height, right.height)
                index += 2
            } else {
                let single = subviews[index].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
                totalHeight += single.height
                index += 1
            }
        }

        return CGSize(width: totalWidth, height: totalHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard !subviews.isEmpty else { return }
        let totalWidth = max(0, bounds.width)
        let columns = columnCount(for: totalWidth)
        let columnWidth = columns == 2
            ? max(0, (totalWidth - spacing) / 2)
            : totalWidth

        var y = bounds.minY
        var index = 0
        while index < subviews.count {
            if columns == 2 && index + 1 < subviews.count {
                let left = subviews[index].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
                let right = subviews[index + 1].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
                let rowHeight = max(left.height, right.height)
                let cellProposal = ProposedViewSize(width: columnWidth, height: rowHeight)

                subviews[index].place(
                    at: CGPoint(x: bounds.minX, y: y),
                    anchor: .topLeading,
                    proposal: cellProposal
                )
                subviews[index + 1].place(
                    at: CGPoint(x: bounds.minX + columnWidth + spacing, y: y),
                    anchor: .topLeading,
                    proposal: cellProposal
                )
                y += rowHeight + spacing
                index += 2
            } else {
                let single = subviews[index].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
                subviews[index].place(
                    at: CGPoint(x: bounds.minX, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: columnWidth, height: single.height)
                )
                y += single.height + spacing
                index += 1
            }
        }
    }
}

/// Places the product title and stock badge side-by-side when the single-line
/// badge fits without pinching the title, and falls back to stacking the badge
/// below the title (wrapping inside the card width if needed) for long stock or
/// unit strings, narrow screens, or enlarged Dynamic Type sizes.
private struct QuickSellHeaderLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 4
    var maxBadgeWidthShare: CGFloat = 0.52
    var minWrappedTitleHeightMultiple: CGFloat = 3.0

    private func canPlaceSideBySide(
        availableWidth: CGFloat,
        titleSingleLine: CGSize,
        badgeSingleLine: CGSize
    ) -> Bool {
        let remainingForTitle = availableWidth - badgeSingleLine.width - horizontalSpacing
        guard remainingForTitle > 0 else { return false }

        if titleSingleLine.width <= remainingForTitle {
            return true
        }

        let minWrappedTitleWidth = titleSingleLine.height * minWrappedTitleHeightMultiple
        return badgeSingleLine.width <= availableWidth * maxBadgeWidthShare
            && remainingForTitle >= minWrappedTitleWidth
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let title = subviews[0]
        let badge = subviews[1]

        let titleSingleLine = title.sizeThatFits(.unspecified)
        let badgeSingleLine = badge.sizeThatFits(.unspecified)

        guard let proposedWidth = proposal.width, proposedWidth.isFinite, proposedWidth > 0 else {
            return CGSize(
                width: titleSingleLine.width + horizontalSpacing + badgeSingleLine.width,
                height: max(titleSingleLine.height, badgeSingleLine.height)
            )
        }

        if canPlaceSideBySide(
            availableWidth: proposedWidth,
            titleSingleLine: titleSingleLine,
            badgeSingleLine: badgeSingleLine
        ) {
            let titleMaxWidth = max(0, proposedWidth - badgeSingleLine.width - horizontalSpacing)
            let titleSize = title.sizeThatFits(ProposedViewSize(width: titleMaxWidth, height: nil))
            return CGSize(
                width: proposedWidth,
                height: max(titleSize.height, badgeSingleLine.height)
            )
        }

        let titleSize = title.sizeThatFits(ProposedViewSize(width: proposedWidth, height: nil))
        let badgeSize = badgeSingleLine.width > proposedWidth
            ? badge.sizeThatFits(ProposedViewSize(width: proposedWidth, height: nil))
            : badgeSingleLine
        return CGSize(
            width: proposedWidth,
            height: titleSize.height + verticalSpacing + badgeSize.height
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard subviews.count == 2 else { return }
        let title = subviews[0]
        let badge = subviews[1]

        let availableWidth = bounds.width
        let titleSingleLine = title.sizeThatFits(.unspecified)
        let badgeSingleLine = badge.sizeThatFits(.unspecified)

        if availableWidth > 0, canPlaceSideBySide(
            availableWidth: availableWidth,
            titleSingleLine: titleSingleLine,
            badgeSingleLine: badgeSingleLine
        ) {
            let titleMaxWidth = max(0, availableWidth - badgeSingleLine.width - horizontalSpacing)
            title.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: titleMaxWidth, height: nil)
            )
            badge.place(
                at: CGPoint(x: bounds.maxX, y: bounds.minY),
                anchor: .topTrailing,
                proposal: .unspecified
            )
            return
        }

        let widthProposal = availableWidth > 0
            ? ProposedViewSize(width: availableWidth, height: nil)
            : .unspecified
        let titleSize = title.sizeThatFits(widthProposal)
        title.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: widthProposal
        )

        let badgeProposal: ProposedViewSize = (availableWidth > 0 && badgeSingleLine.width > availableWidth)
            ? ProposedViewSize(width: availableWidth, height: nil)
            : .unspecified
        badge.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + titleSize.height + verticalSpacing),
            anchor: .topLeading,
            proposal: badgeProposal
        )
    }
}
