import SwiftUI
import LumaDomain
import LumaStore

/// D08 Detail produk: summary, balance, price, cost, stock history and the
/// archive/restore action.
struct ProductDetailView: View {
    @ObservedObject var catalog: ProductCatalogModel
    let productID: UUID
    let scanner: any BarcodeStore
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var product: Product?
    @State private var movements: [StockMovement] = []
    @State private var units: [ProductUnit] = []
    @State private var isLoading = true
    @State private var isWorking = false
    @State private var showEdit = false
    @State private var showReceipt = false
    @State private var showCount = false
    @State private var showArchiveConfirm = false
    @State private var showUnitForm = false
    @State private var editingUnit: ProductUnit?
    @State private var archiveUnitTarget: ProductUnit?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(LumaTheme.helper)
                        .foregroundStyle(LumaTheme.amber)
                }

                if let product {
                    summaryCard(product)
                    if product.isActive {
                        stockQuickActions(product)
                    }
                    if !product.isActive {
                        archivedNotice
                    }
                    unitSection(product)
                    movementSection
                } else if isLoading {
                    ProgressView("Memuat produk…")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 32)
                }
            }
            .padding(16)
        }
        .background(LumaTheme.paper.ignoresSafeArea())
        .navigationTitle(product?.name ?? "Produk")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if let product {
                        if product.isActive {
                            Button {
                                showEdit = true
                            } label: {
                                Label("Edit produk", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                showArchiveConfirm = true
                            } label: {
                                Label("Arsipkan produk", systemImage: "archivebox")
                            }
                        } else {
                            Button {
                                Task { await restore() }
                            } label: {
                                Label("Pulihkan produk", systemImage: "arrow.uturn.backward")
                            }
                        }
                    }
                } label: {
                    Label("Aksi produk", systemImage: "ellipsis.circle")
                }
                .disabled(product == nil || isWorking)
            }
        }
        .task { await load() }
        .sheet(isPresented: $showUnitForm) {
            if let product {
                UnitFormView(
                    catalog: catalog,
                    product: product,
                    unit: editingUnit
                ) { _ in
                    Task { await load() }
                    onChanged()
                }
            }
        }
        .confirmationDialog(
            "Arsipkan satuan ini?",
            isPresented: Binding(
                get: { archiveUnitTarget != nil },
                set: { if !$0 { archiveUnitTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Arsipkan", role: .destructive) {
                if let target = archiveUnitTarget {
                    archiveUnitTarget = nil
                    Task { await archiveUnit(target) }
                }
            }
            Button("Batal", role: .cancel) { archiveUnitTarget = nil }
        } message: {
            Text("Satuan ini tidak bisa dipakai untuk penjualan baru. Riwayat dan struk lama tetap menampilkan namanya.")
        }
        .sheet(isPresented: $showReceipt) {
            if let product {
                StockReceiptView(
                    catalog: catalog,
                    product: product,
                    units: units.filter(\.isActive)
                ) { _ in
                    Task { await load() }
                    onChanged()
                }
            }
        }
        .sheet(isPresented: $showCount) {
            if let product {
                StockCountView(
                    catalog: catalog,
                    product: product
                ) {
                    Task { await load() }
                    onChanged()
                }
            }
        }
        .sheet(isPresented: $showEdit) {
            ProductFormView(catalog: catalog, product: product, scanner: scanner) { _ in
                Task { await load() }
                onChanged()
            }
        }
        .confirmationDialog(
            "Arsipkan produk ini?",
            isPresented: $showArchiveConfirm,
            titleVisibility: .visible
        ) {
            Button("Arsipkan", role: .destructive) {
                Task { await archive() }
            }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Produk disembunyikan dari daftar aktif. Riwayat stok tetap tersimpan dan produk bisa dipulihkan nanti.")
        }
    }

    // MARK: - Sections

    private func summaryCard(_ product: Product) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(product.name)
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)
                    .accessibilityIdentifier("product-detail-name")
                Spacer(minLength: 8)
                if !product.isActive {
                    Text("Diarsipkan")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(LumaTheme.sage, in: Capsule())
                        .foregroundStyle(LumaTheme.forest)
                }
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Harga jual")
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    Text(MoneyDisplay.rupiah(product.sellingPrice))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(LumaTheme.ink)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Stok")
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    Text(ProductFormat.stock(product.balance, unit: product.baseUnitLabel))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(
                            product.balance.isNegative ? LumaTheme.amber : LumaTheme.ink
                        )
                        .accessibilityIdentifier("product-detail-balance")
                    if product.balance.isNegative {
                        Text("Stok minus")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LumaTheme.amber)
                            .accessibilityIdentifier("product-detail-stock-negative")
                    }
                }
            }

            Divider()

            detailRow("Satuan dasar", product.baseUnitLabel)
            detailRow("Kelipatan jual", product.baseIncrement.displayText)
            if let category = product.category {
                detailRow("Kategori", category)
            }
            detailRow("Barcode", product.barcode ?? ProductFormat.notSet, monospaced: product.barcode != nil)
            detailRow(
                "Biaya terakhir",
                product.lastCost.map { MoneyDisplay.rupiah($0) } ?? "Belum dicatat"
            )
            if let source = product.costSource {
                detailRow("Sumber biaya", source.displayName)
            }
            detailRow("Ditambahkan", ProductFormat.date(product.createdAt))
        }
        .padding(16)
        .background(LumaTheme.sage.opacity(0.5), in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    /// D08 unit list: the base unit first, then every alternative unit with its
    /// base-equivalent, its price and how the current balance reads in it.
    private func unitSection(_ product: Product) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Satuan")
                    .font(LumaTheme.sectionTitle)
                    .foregroundStyle(LumaTheme.ink)
                Spacer()
                if product.isActive {
                    Button {
                        editingUnit = nil
                        showUnitForm = true
                    } label: {
                        Label("Tambah satuan", systemImage: "plus")
                            .font(LumaTheme.helper)
                            .frame(minHeight: LumaTheme.minimumHitTarget)
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("product-add-unit")
                }
            }

            VStack(spacing: 0) {
                ForEach(units) { unit in
                    UnitRow(
                        unit: unit,
                        baseUnitLabel: product.baseUnitLabel,
                        balance: product.balance,
                        canEdit: product.isActive && unit.isActive,
                        onEdit: {
                            editingUnit = unit
                            showUnitForm = true
                        },
                        onArchive: { archiveUnitTarget = unit }
                    )
                    if unit.id != units.last?.id {
                        Divider()
                    }
                }
            }
            .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                    .stroke(LumaTheme.ink.opacity(0.1))
            )

            if product.hasMovements {
                Text("Satuan dasar terkunci karena produk sudah punya riwayat stok.")
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
            }
        }
    }

    /// D08 quick stock actions: the entry points to D10 and D11.
    private func stockQuickActions(_ product: Product) -> some View {
        HStack(spacing: 12) {
            Button {
                showReceipt = true
            } label: {
                Label("Terima stok", systemImage: "shippingbox")
                    .font(LumaTheme.helper)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .accessibilityIdentifier("product-receive-stock")

            Button {
                showCount = true
            } label: {
                Label("Koreksi stok", systemImage: "checklist")
                    .font(LumaTheme.helper)
                    .frame(maxWidth: .infinity, minHeight: LumaTheme.minimumHitTarget)
            }
            .buttonStyle(.bordered)
            .tint(LumaTheme.forest)
            .accessibilityIdentifier("product-correct-stock")
        }
    }

    private var archivedNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Produk diarsipkan")
                .font(LumaTheme.body.weight(.semibold))
                .foregroundStyle(LumaTheme.ink)
            Text("Tidak muncul di daftar aktif. Pulihkan lewat menu di atas untuk menjual atau mengubahnya lagi.")
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.7))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LumaTheme.sage, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
    }

    private var movementSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Riwayat stok")
                .font(LumaTheme.sectionTitle)
                .foregroundStyle(LumaTheme.ink)

            if movements.isEmpty {
                Text("Belum ada pergerakan stok.")
                    .font(LumaTheme.helper)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(movements) { movement in
                        MovementRow(movement: movement, unit: product?.baseUnitLabel ?? "")
                        if movement.id != movements.last?.id {
                            Divider()
                        }
                    }
                }
                .background(LumaTheme.paper, in: RoundedRectangle(cornerRadius: LumaTheme.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: LumaTheme.cornerRadius)
                        .stroke(LumaTheme.ink.opacity(0.1))
                )
            }
        }
    }

    private func detailRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? .subheadline.monospaced() : LumaTheme.helper)
                .foregroundStyle(LumaTheme.ink)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - Actions

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            product = try await catalog.product(id: productID)
            if let product {
                movements = try await catalog.stockMovements(productID: product.id)
                units = try await catalog.units(productID: product.id)
            } else {
                movements = []
                units = []
            }
            errorMessage = nil
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Detail produk gagal dimuat. Coba lagi."
            )
        }
    }

    private func archive() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await catalog.archive(id: productID)
            onChanged()
            dismiss()
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Produk gagal diarsipkan. Coba lagi."
            )
        }
    }

    private func archiveUnit(_ unit: ProductUnit) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await catalog.archiveUnit(id: unit.id)
            await load()
            onChanged()
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Satuan gagal diarsipkan. Coba lagi."
            )
        }
    }

    private func restore() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await catalog.restore(id: productID)
            onChanged()
            await load()
        } catch {
            errorMessage = StoreErrorMessage.text(
                for: error,
                fallback: "Produk gagal dipulihkan. Coba lagi."
            )
        }
    }
}

/// One unit of D08: its base-equivalent, its price, and how the recorded
/// balance reads in that unit when the conversion is exact.
private struct UnitRow: View {
    let unit: ProductUnit
    let baseUnitLabel: String
    let balance: Quantity
    let canEdit: Bool
    let onEdit: () -> Void
    let onArchive: () -> Void

    private var balanceInUnit: String? {
        guard !unit.isBase,
              let converted = try? UnitMath.unitQuantity(
                baseThousandths: balance.thousandths,
                factorThousandths: unit.factor.thousandths
              ) else {
            return nil
        }
        return ProductFormat.stock(Quantity(thousandths: converted), unit: unit.label)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(unit.label)
                        .font(LumaTheme.body.weight(.semibold))
                        .foregroundStyle(LumaTheme.ink)
                    if unit.isBase {
                        Text("Dasar")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(LumaTheme.sage, in: Capsule())
                            .foregroundStyle(LumaTheme.forest)
                    }
                    if !unit.isActive {
                        Text("Diarsipkan")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LumaTheme.amber)
                    }
                }
                if let equivalence = unit.equivalenceText(baseUnitLabel: baseUnitLabel) {
                    Text(equivalence)
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
                Text(
                    unit.sellingPrice.map { MoneyDisplay.rupiah($0) + " per " + unit.label }
                        ?? "Tidak dijual, hanya untuk hitung stok"
                )
                .font(.caption)
                .foregroundStyle(LumaTheme.ink.opacity(0.6))
                if let balanceInUnit {
                    Text("Stok setara \(balanceInUnit)")
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
                if let barcode = unit.barcode {
                    Text("Barcode \(barcode)")
                        .font(.caption.monospaced())
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
            }

            Spacer(minLength: 8)

            if canEdit && !unit.isBase {
                Menu {
                    Button {
                        onEdit()
                    } label: {
                        Label("Edit satuan", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        onArchive()
                    } label: {
                        Label("Arsipkan satuan", systemImage: "archivebox")
                    }
                } label: {
                    Label("Aksi satuan", systemImage: "ellipsis.circle")
                }
            }
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}

/// One row of the stock history: what happened, when, and the balance after.
private struct MovementRow: View {
    let movement: StockMovement
    let unit: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(movement.kind.displayName)
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(LumaTheme.ink)
                Text(ProductFormat.date(movement.occurredAt))
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.6))
                if let note = ProductFormat.movementNote(movement) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
                if let cost = movement.unitCost {
                    Text("Biaya \(MoneyDisplay.rupiah(cost)) per \(unit)")
                        .font(.caption)
                        .foregroundStyle(LumaTheme.ink.opacity(0.6))
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(ProductFormat.signed(movement.quantityDelta))
                    .font(LumaTheme.body.weight(.semibold))
                    .foregroundStyle(
                        movement.quantityDelta.isNegative ? LumaTheme.amber : LumaTheme.forest
                    )
                Text("Saldo \(ProductFormat.stock(movement.balanceAfter, unit: unit))")
                    .font(.caption)
                    .foregroundStyle(LumaTheme.ink.opacity(0.65))
            }
        }
        .padding(12)
        .accessibilityElement(children: .combine)
    }
}
