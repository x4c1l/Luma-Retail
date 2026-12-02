import SwiftUI
import LumaDomain
import LumaStore

/// D20 Penjualan: the window chosen on D21, its totals, and the saved sales
/// grouped by business date. Each row opens its D18 detail, which carries the
/// stored receipt and the full-void action.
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

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    periodControl

                    SalesDayCard(
                        day: sales.cardDay,
                        title: sales.cardTitle,
                        dateLabel: sales.cardDateLabel,
                        cancellationTitle: sales.cardCancellationTitle,
                        quietMessage: sales.cardQuietMessage,
                        errorMessage: sales.cardError,
                        retry: { Task { await sales.retryCard() } }
                    )

                    if sales.isVoidOnlyPeriod {
                        voidOnlyNotice
                    }

                    activityContent
                }
                .padding(16)
            }
            .background(LumaTheme.paper.ignoresSafeArea())
            .navigationTitle("Penjualan")
            .searchable(
                text: $sales.searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Cari referensi atau produk"
            )
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Jual Cepat", systemImage: "cart") { sheet = .cart }
                        .accessibilityIdentifier("sales-quick-sale")
                }
            }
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
                    PeriodPickerSheet(selected: sales.period) { option in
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

    // MARK: Period control (D21)

    private var periodControl: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)

            Button { sheet = .period } label: {
                Label(sales.period.displayName, systemImage: "calendar")
                    .font(LumaTheme.helper.weight(.semibold))
                    .foregroundStyle(LumaTheme.forest)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
                    .background(LumaTheme.sage, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sales-period-control")
            .accessibilityLabel("Periode: \(sales.period.displayName)")
            .accessibilityHint("Membuka pilihan periode")
        }
    }

    // MARK: Activity

    @ViewBuilder
    private var activityContent: some View {
        if sales.activity.isEmpty {
            emptyState
        } else {
            if let message = sales.activityError {
                VStack(spacing: 8) {
                    errorBanner(message)
                    retryButton
                }
            }

            ForEach(sales.activity) { day in
                activitySection(day)
            }
        }
    }

    private func activitySection(_ day: SalesActivityDay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(dayHeading(day.businessDate))
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
                .accessibilityAddTraits(.isHeader)

            ForEach(day.sales) { summary in
                Button { sheet = .sale(summary) } label: {
                    SaleRow(summary: summary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sales-row")
            }

            ForEach(day.voids) { voided in
                Button { sheet = .voided(voided) } label: {
                    VoidedSaleRow(voided: voided)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sales-void-row")
            }
        }
    }

    /// "Hari ini" needs the shop's own day key; every other date keeps the
    /// readable form so nothing depends on the device time zone.
    private func dayHeading(_ businessDate: String) -> String {
        if businessDate == sales.today?.businessDate {
            return "Hari ini"
        }
        return SalesDayCard.dayText(businessDate)
    }

    // MARK: States

    private var voidOnlyNotice: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(sales.voidOnlyTitle)
                .font(LumaTheme.helper.weight(.semibold))
                .foregroundStyle(LumaTheme.amber)
            Text("Tidak ada penjualan tercatat. Angka di atas adalah pengurangan dari transaksi yang dibatalkan.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .accessibilityIdentifier("sales-void-only")
    }

    @ViewBuilder
    private var emptyState: some View {
        if sales.isLoadingActivity {
            ProgressView("Memuat penjualan…")
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
        } else if let message = sales.activityError {
            VStack(spacing: 12) {
                errorBanner(message)
                retryButton
            }
        } else if sales.hasSearch {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 36))
                    .foregroundStyle(LumaTheme.ink.opacity(0.35))
                Text("Tidak ada yang cocok")
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)
                Text("Coba referensi nomor struk atau nama produk lain. Total periode tidak ikut berubah.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .accessibilityIdentifier("sales-no-matches")
        } else {
            VStack(spacing: 12) {
                Image(systemName: "receipt")
                    .font(.system(size: 40))
                    .foregroundStyle(LumaTheme.ink.opacity(0.35))

                Text(sales.period == .today ? "Belum ada penjualan" : "Belum ada penjualan di periode ini")
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)
                    .multilineTextAlignment(.center)

                Text(
                    sales.period == .today
                        ? "Transaksi yang tersimpan akan muncul di sini dan bisa dibuka lagi sebagai struk."
                        : "Pilih periode lain atau mulai penjualan baru. Transaksi tersimpan akan muncul di sini."
                )
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
                .multilineTextAlignment(.center)

                Button(action: { sheet = .cart }) {
                    Label("Jual Cepat", systemImage: "cart")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(LumaTheme.forest)
                .accessibilityIdentifier("sales-empty-quick-sale")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(LumaTheme.helper)
            .foregroundStyle(LumaTheme.amber)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var retryButton: some View {
        Button("Coba lagi") {
            Task { await sales.retryActivity() }
        }
        .buttonStyle(.bordered)
        .tint(LumaTheme.forest)
        .frame(minHeight: LumaTheme.minimumHitTarget)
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

/// D21: a short sheet with the four windows. Choosing one applies it and
/// closes; dismissing without a choice leaves the current window in place.
struct PeriodPickerSheet: View {
    let selected: SalesPeriod
    let onSelect: (SalesPeriod) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(SalesPeriod.allCases) { option in
                Button {
                    onSelect(option)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Text(option.displayName)
                            .font(LumaTheme.body)
                            .foregroundStyle(LumaTheme.ink)

                        Spacer(minLength: 0)

                        if option == selected {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(LumaTheme.forest)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: LumaTheme.minimumHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("period-option-\(option.rawValue)")
                .accessibilityAddTraits(option == selected ? [.isSelected] : [])
            }
            .navigationTitle("Periode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                        .accessibilityIdentifier("period-close")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// One row of a sales list: reference, time, total and tender. Shared by the
/// Penjualan list and Beranda's recent activity so a sale reads the same way.
struct SaleRow: View {
    let summary: SaleSummary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.reference)
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                Text("\(ProductFormat.date(summary.occurredAt)) · \(methodText)")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(MoneyDisplay.rupiah(summary.total))
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                if summary.status == .voided {
                    Text("Batal")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LumaTheme.amber)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
        }
        .padding(12)
        .frame(minHeight: LumaTheme.minimumHitTarget + 12)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.ink.opacity(0.1))
        )
        .contentShape(Rectangle())
    }

    private var methodText: String {
        summary.method?.displayName ?? "Tanpa pembayaran"
    }
}

/// A cancellation posted on this date. The money is shown as a reversal and
/// the row names the original transaction and its own date, so both events stay
/// traceable from D20.
struct VoidedSaleRow: View {
    let voided: VoidedSale

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pembatalan · \(voided.reference)")
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                Text("Transaksi \(SalesDayCard.dayText(voided.saleBusinessDate)) · \(methodText)")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(MoneyDisplay.rupiah(Money(rupiah: -voided.total.rupiah)))
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.amber)
                Text("Batal")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LumaTheme.amber)
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LumaTheme.ink.opacity(0.4))
        }
        .padding(12)
        .frame(minHeight: LumaTheme.minimumHitTarget + 12)
        .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                .stroke(LumaTheme.amber.opacity(0.35))
        )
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

/// The figures for a day or a D21 window, shown the same way on Beranda (D04)
/// and Penjualan (D20).
///
/// Net item revenue is before PPN; the Tunai and QRIS figures are the recorded
/// payments, PPN included, which is why they can add up to more than the item
/// total. The estimated gross profit (RPT-02) sits under the payment figures:
/// discounted revenue less the cost captured on each line, with a coverage
/// sentence only when part of the window has no recorded cost. Voids are shown
/// separately with their original reference, because their money is already
/// subtracted from the figures above.
///
/// `errorMessage` reaches the card itself: a failed first read shows a retry
/// instead of a permanent spinner (Sentinel finding on the stage-2 candidate).
struct SalesDayCard: View {
    /// `nil` until the first read finishes.
    let day: SalesDay?
    var title: String = "Penjualan hari ini"
    var dateLabel: String? = nil
    var cancellationTitle: String = "Dibatalkan hari ini"
    var quietMessage: String = "Belum ada penjualan hari ini."
    var errorMessage: String? = nil
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.7))
                Spacer(minLength: 0)
                if let label = dateLabel ?? day.map({ Self.dayText($0.businessDate) }) {
                    Text(label)
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.55))
                }
            }

            if let day {
                Text(MoneyDisplay.rupiah(day.netSales))
                    .font(LumaTheme.screenTitle.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
                    .accessibilityIdentifier("summary-net")
                    .accessibilityLabel(
                        "Penjualan bersih sebelum PPN \(MoneyDisplay.rupiah(day.netSales))"
                    )

                Text("Sebelum PPN")
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.55))

                Rectangle()
                    .fill(LumaTheme.ink.opacity(0.12))
                    .frame(height: 1)

                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    metric("Tunai", day.cashTotal, identifier: "summary-cash")
                    metric("QRIS", day.qrisTotal, identifier: "summary-qris")
                }

                profitSection(day)

                Text(transactionText(day.saleCount))
                    .font(LumaTheme.helper.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink.opacity(0.75))
                    .accessibilityIdentifier("summary-count")

                if day.isQuiet {
                    Text(quietMessage)
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.55))
                } else if day.voidCount > 0 {
                    voidSection(day)
                }

                if errorMessage != nil {
                    failureRow
                }
            } else if let errorMessage {
                Text(errorMessage)
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.amber)
                    .accessibilityIdentifier("summary-error")
                retryButton
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Memuat ringkasan…")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    /// Estimated gross profit (RPT-02, story 4.2). The amount is nil when the
    /// window cannot be estimated: no eligible line at all, or none with a
    /// captured cost. Both render "—" and their own sentence, never Rp0.
    private func profitSection(_ day: SalesDay) -> some View {
        let profit = day.grossProfit
        let amountText = profit.amount.map(MoneyDisplay.rupiah) ?? "—"
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Estimasi laba kotor")
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.55))
                Spacer(minLength: 8)
                Text(amountText)
                    .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LumaTheme.ink)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Estimasi laba kotor \(amountText)")
            .accessibilityIdentifier("summary-profit")

            if let coverage = profit.coverageText {
                Text(coverage)
                    .font(.caption2)
                    .foregroundStyle(LumaTheme.ink.opacity(0.55))
                    .accessibilityIdentifier("summary-profit-coverage")
            }

            if let note = profitNote(profit, day: day) {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(
                        profit.hasNoRecordedCost ? LumaTheme.amber : LumaTheme.ink.opacity(0.55)
                    )
                    .accessibilityIdentifier("summary-profit-note")
            }
        }
    }

    /// The sentence under the amount. An empty window already says it in the
    /// card's own quiet line, so the note is not repeated twice.
    private func profitNote(_ profit: GrossProfit, day: SalesDay) -> String? {
        guard !day.isQuiet else { return nil }
        return profit.noteText
    }

    private var failureRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                errorMessage ?? "Ringkasan gagal dimuat.",
                systemImage: "exclamationmark.triangle"
            )
            .font(.caption)
            .foregroundStyle(LumaTheme.amber)
            .accessibilityIdentifier("summary-error")

            retryButton
        }
    }

    private var retryButton: some View {
        Button("Coba lagi") { retry?() }
            .font(LumaTheme.helper.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .frame(minHeight: LumaTheme.minimumHitTarget)
            .accessibilityIdentifier("summary-retry")
    }

    private func metric(_ title: String, _ money: Money, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(LumaTheme.ink.opacity(0.55))
            Text(MoneyDisplay.rupiah(money))
                .font(LumaTheme.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(LumaTheme.ink)
                .accessibilityIdentifier(identifier)
                .accessibilityLabel("\(title) tercatat \(MoneyDisplay.rupiah(money))")
        }
    }

    /// The window's voids, apart from the figures above: count, money taken
    /// back, and the original sale so both events stay traceable.
    private func voidSection(_ day: SalesDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(
                "\(cancellationTitle): \(day.voidCount) transaksi · "
                    + MoneyDisplay.rupiah(day.voidedTotal)
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(LumaTheme.amber)
            .accessibilityIdentifier("summary-void")

            Text("Sudah dikurangkan dari angka di atas.")
                .font(.caption2)
                .foregroundStyle(LumaTheme.ink.opacity(0.55))

            ForEach(day.voids.prefix(3)) { voided in
                Text("\(voided.reference) · transaksi \(Self.dayText(voided.saleBusinessDate))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }
            if day.voids.count > 3 {
                Text("+\(day.voids.count - 3) pembatalan lain")
                    .font(.caption2)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }
        }
    }

    /// "Transaksi tercatat", not "selesai": the count includes sales that were
    /// cancelled later, while their money is already reversed above. RPT-01
    /// says "completed transaction count", so the wording difference is noted
    /// for review instead of changing the proven count.
    private func transactionText(_ count: Int) -> String {
        switch count {
        case 0: return "Belum ada transaksi tercatat"
        case 1: return "1 transaksi tercatat"
        default: return "\(count) transaksi tercatat"
        }
    }

    /// `2026-12-01` reads as `1 Des 2026` without a formatter, so the card
    /// cannot drift with the device locale or time zone.
    static func dayText(_ businessDate: String) -> String {
        let parts = businessDate.split(separator: "-")
        guard parts.count == 3,
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month) else {
            return businessDate
        }
        let months = [
            "Jan", "Feb", "Mar", "Apr", "Mei", "Jun",
            "Jul", "Agu", "Sep", "Okt", "Nov", "Des"
        ]
        return "\(day) \(months[month - 1]) \(parts[0])"
    }
}
