import SwiftUI
import LumaDomain
import LumaStore

/// D20 Penjualan (`d20_penjualan/code.html` Glacier Blue): top header with
/// transaction count, D21 period pill, and `Jual Cepat` cart trigger; Deep
/// Glacier revenue hero card (`Penjualan bersih`, `Tunai`, `QRIS`, `Est. laba`)
/// paired with honest cost-coverage / PPN / cancellation disclosures; inline
/// search bar; and date-grouped white cards of paid and voided transactions.
///
/// Search filters the visible rows only. Every total above the list comes from
/// the window summary, so typing a reference or an old product name never
/// changes the money the screen reports.
struct SalesView: View {
    let cart: CartModel
    @ObservedObject var sales: SalesHistoryModel
    let catalog: ProductCatalogModel
    let scanner: any BarcodeStore

    /// One sheet slot for the whole screen. SwiftUI presents reliably from a
    /// single `sheet(item:)`, so D21, Jual Cepat and D18 share it instead of
    /// stacking three sheet modifiers on the same view.
    @State private var sheet: SalesSheet?
    @FocusState private var searchFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header

                    SalesDayCard(
                        day: sales.cardDay,
                        title: sales.cardTitle,
                        dateLabel: sales.cardDateLabel,
                        cancellationTitle: sales.cardCancellationTitle,
                        quietMessage: sales.cardQuietMessage,
                        errorMessage: sales.cardError,
                        retry: { Task { await sales.retryCard() } }
                    )

                    searchBar

                    if sales.isVoidOnlyPeriod {
                        voidOnlyNotice
                    }

                    activityContent
                }
                .padding(.horizontal, LumaTheme.gutterMD)
                .padding(.top, 10)
                .padding(.bottom, 88)
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                Task { await sales.load() }
            }
            .refreshable { await sales.load() }
            // A keystroke changes the list's intent at once, so rows for the
            // previous query cannot stay under the new text while the debounce
            // waits. The read itself happens in the task below.
            .onChange(of: sales.searchText) { _, _ in
                sales.noteQueryChanged()
            }
            // One debounced re-read per search change; a cancelled task never
            // touches the store. A period change reloads on its own.
            .task(id: sales.searchText) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                await sales.applySearch()
            }
            .sheet(item: $sheet, onDismiss: {
                // A sale, a void or a period change moves the figures and the
                // rows, so the screen re-reads once the sheet closes.
                Task { await sales.load() }
            }) { item in
                switch item {
                case .period:
                    PeriodPickerSheet(
                        selected: sales.period,
                        subtitleProvider: { sales.periodOptionSubtitle($0) }
                    ) { option in
                        sales.selectPeriod(option)
                    }
                case .cart:
                    CartView(model: cart, catalog: catalog, scanner: scanner)
                case .sale(let summary):
                    SaleDetailView(
                        model: sales.detailModel(for: summary),
                        onDone: { sheet = nil }
                    )
                case .voided(let voided):
                    SaleDetailView(
                        model: sales.detailModel(for: voided),
                        onDone: { sheet = nil }
                    )
                }
            }
        }
    }

    // MARK: - Top Header (`d20_penjualan/code.html:108-118`)

    @ViewBuilder
    private var header: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                headerTitles
                HStack(spacing: 8) {
                    periodPillButton
                    Spacer(minLength: 0)
                    if searchFocused {
                        GlacierKeyboardDoneButton(accessibilityIdentifier: "sales-search-done") {
                            searchFocused = false
                        }
                    } else {
                        quickSaleCircleButton
                    }
                }
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                headerTitles

                Spacer(minLength: 4)

                if searchFocused {
                    GlacierKeyboardDoneButton(accessibilityIdentifier: "sales-search-done") {
                        searchFocused = false
                    }
                } else {
                    periodPillButton
                    quickSaleCircleButton
                }
            }
        }
    }

    private var headerTitles: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Penjualan")
                .lumaHeadlineLG()
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Text(sales.headerTransactionCountText)
                .font(LumaTheme.labelSM.monospacedDigit())
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .lineLimit(1)
                .accessibilityIdentifier("summary-count")
        }
    }

    private var periodPillButton: some View {
        Button {
            searchFocused = false
            sheet = .period
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.system(size: 14, weight: .semibold))
                Text(sales.period.displayName)
                    .font(LumaTheme.labelMD)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(LumaTheme.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: LumaTheme.minimumHitTarget)
            .background(
                Capsule()
                    .fill(LumaTheme.surface)
                    .shadow(color: LumaTheme.navyInk.opacity(0.05), radius: 4, x: 0, y: 2)
            )
            .overlay(
                Capsule()
                    .stroke(LumaTheme.outlineVariant, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sales-period-control")
        .accessibilityLabel("Periode: \(sales.period.displayName)")
        .accessibilityHint("Membuka pilihan periode")
    }

    private var quickSaleCircleButton: some View {
        Button {
            searchFocused = false
            sheet = .cart
        } label: {
            Image(systemName: "cart")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(LumaTheme.onPrimary)
                .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                .background(LumaTheme.primary, in: Circle())
                .shadow(color: LumaTheme.navyInk.opacity(0.1), radius: 4, x: 0, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Jual Cepat")
        .accessibilityIdentifier("sales-quick-sale")
    }

    // MARK: - Search (`d20_penjualan/code.html:143-147`)

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .accessibilityHidden(true)

            TextField("Cari nomor struk atau nama barang", text: $sales.searchText)
                .focused($searchFocused)
                .textFieldStyle(.plain)
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.navyInk)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
                .accessibilityIdentifier("sales-search")

            if !sales.searchText.isEmpty {
                Button {
                    sales.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(LumaTheme.onSurfaceVariant.opacity(0.7))
                        .frame(minWidth: 32, minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hapus pencarian")
                .accessibilityIdentifier("sales-search-clear")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: searchFocused ? LumaTheme.glacierActive : LumaTheme.outline,
            lineWidth: searchFocused ? 1.5 : 1,
            radius: LumaTheme.radiusLG
        )
    }

    // MARK: - Activity (`d20_penjualan/code.html:149-205`)

    @ViewBuilder
    private var activityContent: some View {
        if sales.activity.isEmpty {
            emptyState
        } else {
            if let message = sales.activityError {
                VStack(alignment: .leading, spacing: 10) {
                    errorBanner(message)
                    retryButton
                }
                .padding(LumaTheme.gutterMD)
                .glacierCard(
                    background: LumaTheme.warningContainer,
                    borderColor: LumaTheme.warning.opacity(0.25),
                    radius: LumaTheme.radiusXL
                )
            }

            ForEach(sales.activity) { day in
                activitySection(day)
            }
        }
    }

    private func activitySection(_ day: SalesActivityDay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(dayHeading(day.businessDate))
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(day.sales.enumerated()), id: \.element.id) { index, summary in
                    if index > 0 {
                        rowDivider
                    }
                    Button {
                        searchFocused = false
                        sheet = .sale(summary)
                    } label: {
                        SaleRow(summary: summary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sales-row")
                }

                ForEach(Array(day.voids.enumerated()), id: \.element.id) { index, voided in
                    if !day.sales.isEmpty || index > 0 {
                        rowDivider
                    }
                    Button {
                        searchFocused = false
                        sheet = .voided(voided)
                    } label: {
                        VoidedSaleRow(voided: voided)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sales-void-row")
                }
            }
            .glacierCard(
                background: LumaTheme.surface,
                borderColor: LumaTheme.outlineVariant,
                radius: LumaTheme.radiusXL
            )
            .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(LumaTheme.outlineVariant)
            .frame(height: 1)
    }

    /// "Hari ini" needs the shop's own day key; every other date keeps the
    /// readable form so nothing depends on the device time zone.
    private func dayHeading(_ businessDate: String) -> String {
        if businessDate == sales.today?.businessDate {
            return "Hari ini"
        }
        return SalesDayCard.dayText(businessDate)
    }

    // MARK: - States

    private var voidOnlyNotice: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18))
                .foregroundStyle(LumaTheme.warning)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(sales.voidOnlyTitle)
                    .font(LumaTheme.labelMD)
                    .foregroundStyle(LumaTheme.onWarningContainer)
                Text("Tidak ada penjualan tercatat. Angka di atas adalah pengurangan dari transaksi yang dibatalkan.")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onWarningContainer)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glacierCard(
            background: LumaTheme.warningContainer,
            borderColor: LumaTheme.warning.opacity(0.25),
            radius: LumaTheme.radiusLG
        )
        .accessibilityIdentifier("sales-void-only")
    }

    @ViewBuilder
    private var emptyState: some View {
        if sales.isLoadingActivity {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(LumaTheme.primary)
                Text("Memuat penjualan…")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(LumaTheme.gutterLG)
            .glacierCard(radius: LumaTheme.radiusXL)
        } else if let message = sales.activityError {
            VStack(alignment: .leading, spacing: 12) {
                errorBanner(message)
                retryButton
            }
            .padding(LumaTheme.gutterMD)
            .glacierCard(
                background: LumaTheme.warningContainer,
                borderColor: LumaTheme.warning.opacity(0.25),
                radius: LumaTheme.radiusXL
            )
        } else if sales.hasSearch {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 52, height: 52)
                    .background(
                        LumaTheme.background,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
                    )
                    .accessibilityHidden(true)

                Text("Tidak ada yang cocok")
                    .font(LumaTheme.headlineMD)
                    .foregroundStyle(LumaTheme.navyInk)

                Text("Coba referensi nomor struk atau nama produk lain. Total periode tidak ikut berubah.")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(LumaTheme.gutterLG)
            .glacierCard(radius: LumaTheme.radiusXL)
            .accessibilityIdentifier("sales-no-matches")
        } else {
            VStack(spacing: 12) {
                Image(systemName: "doc.text")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 56, height: 56)
                    .background(
                        LumaTheme.background,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
                    )
                    .accessibilityHidden(true)

                Text(sales.period == .today ? "Belum ada penjualan" : "Belum ada penjualan di periode ini")
                    .font(LumaTheme.headlineMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .multilineTextAlignment(.center)

                Text(
                    sales.period == .today
                        ? "Transaksi yang tersimpan akan muncul di sini dan bisa dibuka lagi untuk melihat struk atau detail."
                        : "Pilih periode lain atau mulai penjualan baru. Transaksi tersimpan akan muncul di sini."
                )
                .font(LumaTheme.bodyMD)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

                Button {
                    searchFocused = false
                    sheet = .cart
                } label: {
                    Label("Jual Cepat", systemImage: "cart")
                }
                .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: 48))
                .padding(.top, 4)
                .accessibilityIdentifier("sales-empty-quick-sale")
            }
            .frame(maxWidth: .infinity)
            .padding(LumaTheme.gutterLG)
            .glacierCard(radius: LumaTheme.radiusXL)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(LumaTheme.labelMD)
            .foregroundStyle(LumaTheme.onWarningContainer)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var retryButton: some View {
        Button("Coba lagi") {
            Task { await sales.retryActivity() }
        }
        .buttonStyle(GlacierSecondaryPillButtonStyle(minHeight: LumaTheme.minimumHitTarget))
        .accessibilityIdentifier("sales-retry")
    }
}

/// What D20 can present: the D21 period sheet, Jual Cepat, or the D18 detail of
/// a recorded sale and of a cancellation posted on this date (which opens the
/// same detail as the sale it reversed).
private enum SalesSheet: Identifiable {
    case period
    case cart
    case sale(SaleSummary)
    case voided(VoidedSale)

    var id: String {
        switch self {
        case .period: return "period"
        case .cart: return "cart"
        case .sale(let summary): return "sale-\(summary.id.uuidString)"
        case .voided(let voided): return "void-\(voided.id.uuidString)"
        }
    }
}

// MARK: - D21 Pilih Periode (`d21_pilih_periode/code.html`)

/// D21 Pilih Periode: Glacier Blue bottom sheet with the four `SalesPeriod`
/// windows (`Hari ini`, `Minggu ini`, `Bulan ini`, `Semua waktu`), radio
/// selection indicators, and a sticky `Terapkan periode` primary pill CTA.
/// Closing via `X` or swipe-down leaves the active window unchanged.
struct PeriodPickerSheet: View {
    let selected: SalesPeriod
    var subtitleProvider: ((SalesPeriod) -> String)? = nil
    let onSelect: (SalesPeriod) -> Void

    @State private var draftSelection: SalesPeriod
    @Environment(\.dismiss) private var dismiss

    init(
        selected: SalesPeriod,
        subtitleProvider: ((SalesPeriod) -> String)? = nil,
        onSelect: @escaping (SalesPeriod) -> Void
    ) {
        self.selected = selected
        self.subtitleProvider = subtitleProvider
        self.onSelect = onSelect
        _draftSelection = State(initialValue: selected)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sheetHeader

                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(SalesPeriod.allCases.enumerated()), id: \.element.id) { index, option in
                            if index > 0 {
                                Rectangle()
                                    .fill(LumaTheme.outlineVariant)
                                    .frame(height: 1)
                            }
                            periodRow(option)
                        }
                    }
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: LumaTheme.outlineVariant,
                        radius: LumaTheme.radiusXL
                    )
                    .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
                    .padding(.horizontal, LumaTheme.gutterMD)
                    .padding(.top, 20)
                    .padding(.bottom, LumaTheme.gutterLG)
                }
            }
            .background(LumaTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                applyFooter
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var sheetHeader: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(LumaTheme.navyInk)
                    .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                    .background(LumaTheme.background, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tutup pilih periode")
            .accessibilityIdentifier("period-close")

            Spacer()

            Text("Pilih Periode")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            Spacer()
                .frame(width: LumaTheme.minimumHitTarget)
        }
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.vertical, 12)
        .background(LumaTheme.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
        }
    }

    private func periodRow(_ option: SalesPeriod) -> some View {
        let isSelected = option == draftSelection
        let subtitle = subtitleProvider?(option) ?? SalesHistoryModel.periodOptionSubtitle(option, referenceBusinessDate: nil)
        return Button {
            draftSelection = option
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.displayName)
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    Text(subtitle)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                }

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(isSelected ? LumaTheme.primary : LumaTheme.outline)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(minHeight: LumaTheme.minimumHitTarget + 12)
            .background(isSelected ? LumaTheme.primaryContainer.opacity(0.5) : LumaTheme.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("period-option-\(option.rawValue)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var applyFooter: some View {
        Button {
            onSelect(draftSelection)
            dismiss()
        } label: {
            Text("Terapkan periode")
        }
        .buttonStyle(GlacierPrimaryPillButtonStyle(minHeight: 52))
        .accessibilityIdentifier("period-apply")
        .padding(.horizontal, LumaTheme.gutterMD)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(LumaTheme.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(LumaTheme.outlineVariant)
                .frame(height: 1)
        }
    }
}

// MARK: - D20 Transaction Rows (`d20_penjualan/code.html:151-204`)

/// One row of the Penjualan list: payment/void icon tile, reference + tender or
/// `Batal` badge, `HH:mm · items` subline, and right-aligned total (struck
/// through when voided).
struct SaleRow: View {
    let summary: SaleSummary

    private var isVoided: Bool {
        summary.status == .voided
    }

    var body: some View {
        HStack(spacing: 12) {
            leadingIcon

            VStack(alignment: .leading, spacing: 2) {
                if isVoided {
                    HStack(spacing: 6) {
                        Text(summary.reference)
                            .font(LumaTheme.titleMD.monospacedDigit())
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .lineLimit(1)

                        Text("Batal")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onErrorContainer)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(LumaTheme.errorContainer, in: Capsule())
                    }
                } else {
                    Text("\(summary.reference) · \(methodText)")
                        .font(LumaTheme.titleMD.monospacedDigit())
                        .foregroundStyle(LumaTheme.navyInk)
                        .lineLimit(1)
                }

                Text(subtitleText)
                    .font(LumaTheme.labelSM.monospacedDigit())
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Text(MoneyDisplay.rupiah(summary.total))
                    .font(LumaTheme.titleMD.monospacedDigit())
                    .foregroundStyle(isVoided ? LumaTheme.onSurfaceVariant : LumaTheme.navyInk)
                    .strikethrough(isVoided, color: LumaTheme.onSurfaceVariant)
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }

    private var leadingIcon: some View {
        let symbol: String
        let boxBackground: Color
        let iconColor: Color

        if isVoided {
            symbol = "xmark.circle"
            boxBackground = LumaTheme.errorContainer
            iconColor = LumaTheme.error
        } else {
            switch summary.method {
            case .cash:
                symbol = "banknote"
                boxBackground = LumaTheme.background
                iconColor = LumaTheme.primary
            case .qris:
                symbol = "qrcode"
                boxBackground = LumaTheme.primaryContainer
                iconColor = LumaTheme.primary
            case nil:
                symbol = "checkmark.seal"
                boxBackground = LumaTheme.background
                iconColor = LumaTheme.primary
            }
        }

        return Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(iconColor)
            .frame(width: 40, height: 40)
            .background(
                boxBackground,
                in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
            )
            .accessibilityHidden(true)
    }

    private var methodText: String {
        summary.method?.displayName ?? "Tanpa pembayaran"
    }

    private var subtitleText: String {
        let time = ProductFormat.hourMinute(summary.occurredAt)
        if let items = summary.itemSummary, !items.isEmpty {
            return "\(time) · \(items)"
        }
        return isVoided ? "\(time) · \(methodText)" : time
    }
}

/// A cancellation posted on this date. The money is shown as a reversal and
/// the row names the original transaction and its own date, so cross-day voids
/// stay traceable from D20.
struct VoidedSaleRow: View {
    let voided: VoidedSale

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "xmark.circle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LumaTheme.error)
                .frame(width: 40, height: 40)
                .background(
                    LumaTheme.errorContainer,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Pembatalan · \(voided.reference)")
                        .font(LumaTheme.titleMD.monospacedDigit())
                        .foregroundStyle(LumaTheme.navyInk)
                        .lineLimit(1)

                    Text("Batal")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onErrorContainer)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(LumaTheme.errorContainer, in: Capsule())
                }

                Text("Transaksi \(SalesDayCard.dayText(voided.saleBusinessDate)) · \(methodText)")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Text(MoneyDisplay.rupiah(Money(rupiah: -voided.total.rupiah)))
                    .font(LumaTheme.titleMD.monospacedDigit())
                    .foregroundStyle(LumaTheme.error)
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(minHeight: 64)
        .background(LumaTheme.surfaceVariant.opacity(0.55))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Pembatalan transaksi \(voided.reference), "
                + MoneyDisplay.rupiah(voided.total)
        )
    }

    private var methodText: String {
        voided.method?.displayName ?? "Tanpa pembayaran"
    }
}

// MARK: - Deep Glacier Summary Card (`d20_penjualan/code.html:122-141` + `RPT-01/02`)

/// Deep Glacier summary hero card (`Penjualan bersih`, `Tunai`, `QRIS`,
/// `Est. laba`) paired with a conditional white disclosure card for honest
/// PPN payment differences, partial/missing cost coverage (`RPT-02`), and
/// posted cancellations (`RPT-01`).
struct SalesDayCard: View {
    /// `nil` until the first read finishes.
    let day: SalesDay?
    var title: String = "Penjualan hari ini"
    var dateLabel: String? = nil
    var cancellationTitle: String = "Dibatalkan hari ini"
    var quietMessage: String = "Belum ada penjualan hari ini."
    var errorMessage: String? = nil
    var retry: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            heroCard

            if let day, shouldShowDisclosureCard(day) {
                disclosureCard(day)
            }
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let day {
                let hasTaxDiff = day.recordedTotal.rupiah != day.netSales.rupiah
                let netHeading = hasTaxDiff ? "Penjualan bersih · sebelum PPN" : "Penjualan bersih"

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(netHeading)
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.primaryContainer)
                        Spacer(minLength: 4)
                        if let label = dateLabel ?? Optional(Self.dayText(day.businessDate)) {
                            Text(label)
                                .font(LumaTheme.labelSM.monospacedDigit())
                                .foregroundStyle(LumaTheme.primaryContainer)
                        }
                    }

                    Text(MoneyDisplay.rupiah(day.netSales))
                        .font(LumaTheme.displayLG.monospacedDigit())
                        .foregroundStyle(LumaTheme.onPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .accessibilityIdentifier("summary-net")
                        .accessibilityLabel(
                            "Penjualan bersih sebelum PPN \(MoneyDisplay.rupiah(day.netSales))"
                        )
                }

                statBoxes(day)

                if errorMessage != nil {
                    heroFailureRow
                }
            } else if let errorMessage {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.primaryContainer)
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(LumaTheme.labelMD)
                        .foregroundStyle(LumaTheme.warningContainer)
                        .accessibilityIdentifier("summary-error")
                    retryPillButton
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(LumaTheme.onPrimary)
                    Text("Memuat ringkasan…")
                        .font(LumaTheme.bodyMD)
                        .foregroundStyle(LumaTheme.primaryContainer)
                }
                .padding(.vertical, 6)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
                .fill(LumaTheme.primary)
                .shadow(color: LumaTheme.navyInk.opacity(0.08), radius: 10, x: 0, y: 4)
        )
    }

    @ViewBuilder
    private func statBoxes(_ day: SalesDay) -> some View {
        let profitFullText = day.grossProfit.amount.map(MoneyDisplay.rupiah) ?? "—"
        let profitCompactText = day.grossProfit.amount.map(MoneyDisplay.compactRupiah) ?? "—"

        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                statBox(
                    title: "Tunai",
                    value: MoneyDisplay.compactRupiah(day.cashTotal),
                    voiceOverLabel: "Tunai tercatat \(MoneyDisplay.rupiah(day.cashTotal))",
                    identifier: "summary-cash"
                )
                statBox(
                    title: "QRIS",
                    value: MoneyDisplay.compactRupiah(day.qrisTotal),
                    voiceOverLabel: "QRIS tercatat \(MoneyDisplay.rupiah(day.qrisTotal))",
                    identifier: "summary-qris"
                )
                statBox(
                    title: "Est. laba",
                    value: profitCompactText,
                    voiceOverLabel: "Estimasi laba kotor \(profitFullText)",
                    identifier: "summary-profit"
                )
            }
        } else {
            HStack(spacing: 8) {
                statBox(
                    title: "Tunai",
                    value: MoneyDisplay.compactRupiah(day.cashTotal),
                    voiceOverLabel: "Tunai tercatat \(MoneyDisplay.rupiah(day.cashTotal))",
                    identifier: "summary-cash"
                )
                statBox(
                    title: "QRIS",
                    value: MoneyDisplay.compactRupiah(day.qrisTotal),
                    voiceOverLabel: "QRIS tercatat \(MoneyDisplay.rupiah(day.qrisTotal))",
                    identifier: "summary-qris"
                )
                statBox(
                    title: "Est. laba",
                    value: profitCompactText,
                    voiceOverLabel: "Estimasi laba kotor \(profitFullText)",
                    identifier: "summary-profit"
                )
            }
        }
    }

    private func statBox(
        title: String,
        value: String,
        voiceOverLabel: String,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.primaryContainer)
                .lineLimit(1)

            Text(value)
                .font(LumaTheme.labelMD.monospacedDigit())
                .foregroundStyle(LumaTheme.onPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(voiceOverLabel)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.onPrimary.opacity(0.15),
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
        )
    }

    private func shouldShowDisclosureCard(_ day: SalesDay) -> Bool {
        if day.isQuiet { return true }
        let presentation = HomeSummaryPresentation(day: day)
        return presentation.taxDifference != nil
            || day.grossProfit.coverageText != nil
            || profitNote(day.grossProfit, day: day) != nil
            || day.voidCount > 0
    }

    private func disclosureCard(_ day: SalesDay) -> some View {
        let presentation = HomeSummaryPresentation(day: day)
        let profit = day.grossProfit

        return VStack(alignment: .leading, spacing: 6) {
            if day.isQuiet {
                Text(quietMessage)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
            } else {
                if let taxNote = presentation.taxDifference {
                    HStack(spacing: 8) {
                        Text(taxNote.title)
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                        Spacer(minLength: 4)
                        Text(taxNote.amountText)
                            .font(LumaTheme.labelMD.monospacedDigit())
                            .foregroundStyle(LumaTheme.navyInk)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(taxNote.voiceOverText)
                    .accessibilityIdentifier("summary-tax-note")
                }

                if let coverage = profit.coverageText {
                    Text(coverage)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("summary-profit-coverage")
                }

                if let note = profitNote(profit, day: day) {
                    Text(note)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(
                            profit.hasNoRecordedCost ? LumaTheme.warning : LumaTheme.onSurfaceVariant
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("summary-profit-note")
                }

                if day.voidCount > 0 {
                    voidSection(day)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.surface,
            borderColor: LumaTheme.outlineVariant,
            radius: LumaTheme.radiusXL
        )
    }

    /// The sentence under the amount. An empty window already says it in the
    /// card's own quiet line, so the note is not repeated twice.
    private func profitNote(_ profit: GrossProfit, day: SalesDay) -> String? {
        guard !day.isQuiet else { return nil }
        return profit.noteText
    }

    private var heroFailureRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                errorMessage ?? "Ringkasan gagal dimuat.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(LumaTheme.labelSM)
            .foregroundStyle(LumaTheme.warningContainer)
            .accessibilityIdentifier("summary-error")

            retryPillButton
        }
    }

    private var retryPillButton: some View {
        Button("Coba lagi") { retry?() }
            .font(LumaTheme.labelMD)
            .foregroundStyle(LumaTheme.navyInk)
            .padding(.horizontal, 14)
            .frame(minHeight: LumaTheme.minimumHitTarget)
            .background(LumaTheme.surface, in: Capsule())
            .buttonStyle(.plain)
            .accessibilityIdentifier("summary-retry")
    }

    /// The window's voids, apart from the figures above: count, money taken
    /// back, and the original sale so both events stay traceable.
    private func voidSection(_ day: SalesDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(
                "\(cancellationTitle): \(day.voidCount) transaksi · "
                    + MoneyDisplay.rupiah(day.voidedTotal)
            )
            .font(LumaTheme.labelSM.monospacedDigit())
            .foregroundStyle(LumaTheme.onWarningContainer)
            .accessibilityIdentifier("summary-void")

            Text("Sudah dikurangkan dari angka di atas.")
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onWarningContainer.opacity(0.85))

            ForEach(day.voids.prefix(3)) { voided in
                Text("\(voided.reference) · transaksi \(Self.dayText(voided.saleBusinessDate))")
                    .font(LumaTheme.labelSM.monospacedDigit())
                    .foregroundStyle(LumaTheme.onWarningContainer)
            }
            if day.voids.count > 3 {
                Text("+\(day.voids.count - 3) pembatalan lain")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onWarningContainer)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.warningContainer,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
        )
    }

    /// `2026-12-01` reads as `1 Des 2026` without a formatter, so the card
    /// cannot drift with the device locale or time zone.
    static func dayText(_ businessDate: String) -> String {
        SalesHistoryModel.dayText(businessDate)
    }
}
