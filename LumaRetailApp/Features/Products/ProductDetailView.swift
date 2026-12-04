import SwiftUI
import LumaDomain
import LumaStore

/// D08 Detail produk (Glacier Blue): hero product/stock card, 3-column stock
/// actions (Tambah stok, Koreksi stok, Satuan lain), stock movement history,
/// unit & metadata card, and archive/restore action.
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
            VStack(alignment: .leading, spacing: 20) {
                header

                if let errorMessage {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(LumaTheme.warning)
                        Text(errorMessage)
                            .font(LumaTheme.bodyMD)
                            .foregroundStyle(LumaTheme.onWarningContainer)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glacierCard(
                        background: LumaTheme.warningContainer,
                        borderColor: LumaTheme.warning.opacity(0.25),
                        radius: LumaTheme.radiusLG
                    )
                }

                if let product {
                    if !product.isActive {
                        archivedNotice
                    }
                    heroCard(product)
                    if product.isActive {
                        stockQuickActions
                    }
                    movementSection(product)
                    unitAndDetailsSection(product)
                    archiveRestoreButton(product)
                } else if isLoading {
                    ProgressView("Memuat produk…")
                        .tint(LumaTheme.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 32)
                }
            }
            .padding(.horizontal, LumaTheme.gutterMD)
            .padding(.top, 10)
            .padding(.bottom, LumaTheme.gutterLG)
        }
        .background(LumaTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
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

    // MARK: - Header (`d08_detail_produk/code.html:108-117`)

    private var header: some View {
        HStack(spacing: 8) {
            GlacierCircleBackButton(accessibilityLabel: "Kembali ke Produk") {
                dismiss()
            }
            .accessibilityIdentifier("product-detail-back")

            Spacer()

            Text("Detail Produk")
                .font(LumaTheme.headlineMD)
                .foregroundStyle(LumaTheme.navyInk)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if let product, product.isActive {
                Button {
                    showEdit = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Edit")
                            .font(LumaTheme.labelMD)
                    }
                    .foregroundStyle(LumaTheme.primary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: LumaTheme.minimumHitTarget)
                    .background(LumaTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(LumaTheme.outlineVariant, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
                .accessibilityIdentifier("product-detail-edit")
            } else {
                Spacer()
                    .frame(width: LumaTheme.minimumHitTarget)
            }
        }
    }

    // MARK: - Hero Card (`d08_detail_produk/code.html:127-146`)

    private func heroCard(_ product: Product) -> some View {
        let firstAltUnit = units.first { !$0.isBase && $0.isActive }
        let altUnitBadge = firstAltUnit?.equivalenceText(baseUnitLabel: product.baseUnitLabel)

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(product.name)
                        .lumaHeadlineLG()
                        .foregroundStyle(LumaTheme.onPrimary)
                        .accessibilityIdentifier("product-detail-name")

                    if let barcode = product.barcode, !barcode.isEmpty {
                        Text(barcode)
                            .font(LumaTheme.monoReceipt)
                            .foregroundStyle(LumaTheme.primaryContainer)
                    }
                }

                Spacer(minLength: 8)

                if !product.isActive {
                    Text("Diarsipkan")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onWarningContainer)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(LumaTheme.warningContainer, in: Capsule())
                } else if let altUnitBadge {
                    Text(altUnitBadge)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.15), in: Capsule())
                }
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Stok saat ini")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.primaryContainer)

                    Text(ProductFormat.stock(product.balance, unit: product.baseUnitLabel))
                        .font(LumaTheme.headlineMD)
                        .foregroundStyle(LumaTheme.onPrimary)
                        .monospacedDigit()
                        .accessibilityIdentifier("product-detail-balance")

                    if product.balance.isNegative {
                        Text("Stok minus")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onWarningContainer)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(LumaTheme.warningContainer, in: Capsule())
                            .accessibilityIdentifier("product-detail-stock-negative")
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.white.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Harga jual")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.primaryContainer)

                    Text(MoneyDisplay.rupiah(product.sellingPrice))
                        .font(LumaTheme.headlineMD)
                        .foregroundStyle(LumaTheme.onPrimary)
                        .monospacedDigit()
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.white.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusLG, style: .continuous)
                )
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LumaTheme.primary,
            in: RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous)
        )
    }

    // MARK: - 3-Column Stock Actions (`d08_detail_produk/code.html:149-168`)

    private var stockQuickActions: some View {
        HStack(spacing: 10) {
            actionTile(title: "Tambah stok", icon: "plus.square") {
                showReceipt = true
            }
            .accessibilityIdentifier("product-receive-stock")

            actionTile(title: "Koreksi stok", icon: "checklist") {
                showCount = true
            }
            .accessibilityIdentifier("product-correct-stock")

            actionTile(title: "Satuan lain", icon: "shippingbox") {
                editingUnit = nil
                showUnitForm = true
            }
            .accessibilityIdentifier("product-add-unit")
        }
    }

    private func actionTile(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(LumaTheme.primary)
                    .frame(width: 44, height: 44)
                    .background(
                        LumaTheme.background,
                        in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                    )
                    .accessibilityHidden(true)

                Text(title)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.navyInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .glacierCard(
                background: LumaTheme.surface,
                borderColor: LumaTheme.outlineVariant,
                radius: LumaTheme.radiusXL
            )
            .contentShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
    }

    private var archivedNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(LumaTheme.warning)
                .accessibilityHidden(true)

            Text("Produk ini sedang diarsipkan dan tidak muncul di kasir.")
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.onWarningContainer)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glacierCard(
            background: LumaTheme.warningContainer,
            borderColor: LumaTheme.warning.opacity(0.25),
            radius: LumaTheme.radiusXL
        )
    }

    // MARK: - Riwayat Mutasi Stok (`d08_detail_produk/code.html:171-211`)

    private func movementSection(_ product: Product) -> some View {
        let ordered = Array(movements.reversed())
        return VStack(alignment: .leading, spacing: 10) {
            Text("Riwayat mutasi stok")
                .font(LumaTheme.titleMD)
                .foregroundStyle(LumaTheme.navyInk)

            if ordered.isEmpty {
                Text("Belum ada pergerakan stok.")
                    .font(LumaTheme.bodyMD)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glacierCard(
                        background: LumaTheme.surface,
                        borderColor: LumaTheme.outlineVariant,
                        radius: LumaTheme.radiusXL
                    )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, movement in
                        if index > 0 {
                            Rectangle()
                                .fill(LumaTheme.outlineVariant)
                                .frame(height: 1)
                        }
                        MovementRow(movement: movement, unit: product.baseUnitLabel)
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
    }

    // MARK: - Satuan & Info Produk

    private func unitAndDetailsSection(_ product: Product) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Satuan & info produk")
                .font(LumaTheme.titleMD)
                .foregroundStyle(LumaTheme.navyInk)

            VStack(spacing: 0) {
                ForEach(Array(units.enumerated()), id: \.element.id) { index, unit in
                    if index > 0 {
                        Rectangle()
                            .fill(LumaTheme.outlineVariant)
                            .frame(height: 1)
                    }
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
                }

                Rectangle()
                    .fill(LumaTheme.outlineVariant)
                    .frame(height: 1)

                VStack(spacing: 8) {
                    detailRow("Kelipatan jual", "\(product.baseIncrement.displayText) \(product.baseUnitLabel)")
                    if let category = product.category {
                        detailRow("Kategori", category)
                    }
                    detailRow(
                        "Biaya terakhir",
                        product.lastCost.map { MoneyDisplay.rupiah($0) } ?? "Belum dicatat"
                    )
                    if let source = product.costSource {
                        detailRow("Sumber biaya", source.displayName)
                    }
                    detailRow("Ditambahkan", ProductFormat.date(product.createdAt))
                    if product.hasMovements {
                        Text("Satuan dasar terkunci karena produk sudah punya riwayat stok.")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.onSurfaceVariant)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
            .glacierCard(
                background: LumaTheme.surface,
                borderColor: LumaTheme.outlineVariant,
                radius: LumaTheme.radiusXL
            )
            .clipShape(RoundedRectangle(cornerRadius: LumaTheme.radiusXL, style: .continuous))
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
            Spacer(minLength: 12)
            Text(value)
                .font(LumaTheme.labelMD)
                .foregroundStyle(LumaTheme.navyInk)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - Archive / Restore (`d08_detail_produk/code.html:214-217`)

    @ViewBuilder
    private func archiveRestoreButton(_ product: Product) -> some View {
        if product.isActive {
            Button {
                showArchiveConfirm = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "archivebox")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Arsipkan produk")
                        .font(LumaTheme.labelLG)
                }
                .foregroundStyle(LumaTheme.error)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(LumaTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(LumaTheme.outline, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
            .accessibilityIdentifier("product-detail-archive")
        } else {
            Button {
                Task { await restore() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Pulihkan produk")
                        .font(LumaTheme.labelLG)
                }
                .foregroundStyle(LumaTheme.onPrimaryContainer)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(LumaTheme.primaryContainer, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
            .accessibilityIdentifier("product-detail-restore")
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
                        .font(LumaTheme.titleMD)
                        .foregroundStyle(LumaTheme.navyInk)
                    if unit.isBase {
                        Text("Dasar")
                            .font(LumaTheme.labelSM)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(LumaTheme.primaryContainer, in: Capsule())
                            .foregroundStyle(LumaTheme.onPrimaryContainer)
                    }
                    if !unit.isActive {
                        Text("Diarsipkan")
                            .font(LumaTheme.labelSM)
                            .foregroundStyle(LumaTheme.warning)
                    }
                }
                if let equivalence = unit.equivalenceText(baseUnitLabel: baseUnitLabel) {
                    Text(equivalence)
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                }
                Text(
                    unit.sellingPrice.map { MoneyDisplay.rupiah($0) + " per " + unit.label }
                        ?? "Tidak dijual, hanya untuk hitung stok"
                )
                .font(LumaTheme.labelSM)
                .foregroundStyle(LumaTheme.onSurfaceVariant)
                .monospacedDigit()

                if let balanceInUnit {
                    Text("Stok setara \(balanceInUnit)")
                        .font(LumaTheme.labelSM)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
                }
                if let barcode = unit.barcode {
                    Text("Barcode \(barcode)")
                        .font(LumaTheme.monoReceipt)
                        .foregroundStyle(LumaTheme.onSurfaceVariant)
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
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(LumaTheme.primary)
                        .frame(width: LumaTheme.minimumHitTarget, height: LumaTheme.minimumHitTarget)
                }
                .accessibilityLabel("Aksi satuan")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// One row of D08 stock history: contextual icon badge, movement title, date/note, and signed delta.
private struct MovementRow: View {
    let movement: StockMovement
    let unit: String

    private var iconName: String {
        switch movement.kind {
        case .opening, .receipt: return "arrow.down.left"
        case .sale: return "doc.text"
        case .void: return "arrow.uturn.backward"
        case .count: return "slider.horizontal.3"
        }
    }

    private var iconBackground: Color {
        switch movement.kind {
        case .opening, .receipt: return LumaTheme.successContainer
        case .sale, .void: return LumaTheme.background
        case .count: return LumaTheme.warningContainer
        }
    }

    private var iconForeground: Color {
        switch movement.kind {
        case .opening, .receipt: return LumaTheme.success
        case .sale, .void: return LumaTheme.primary
        case .count: return LumaTheme.warning
        }
    }

    private var titleText: String {
        switch movement.kind {
        case .receipt:
            return "Stok masuk"
        case .count:
            if let reason = movement.reason, !reason.isEmpty {
                return "Koreksi · \(reason)"
            }
            return movement.kind.displayName
        default:
            return movement.kind.displayName
        }
    }

    private var subtitleText: String {
        var parts = [ProductFormat.date(movement.occurredAt)]
        if movement.kind != .count, let note = ProductFormat.movementNote(movement) {
            parts.append(note)
        } else if let ref = movement.sourceReference, !ref.isEmpty {
            parts.append(ref)
        }
        if let cost = movement.unitCost {
            parts.append(MoneyDisplay.rupiah(cost) + "/" + unit)
        }
        return parts.joined(separator: " · ")
    }

    private var deltaColor: Color {
        if movement.quantityDelta.thousandths > 0 {
            return LumaTheme.success
        }
        if movement.kind == .count {
            return LumaTheme.error
        }
        return LumaTheme.navyInk
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(iconForeground)
                .frame(width: 40, height: 40)
                .background(
                    iconBackground,
                    in: RoundedRectangle(cornerRadius: LumaTheme.radiusMD, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(LumaTheme.navyInk)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(subtitleText)
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(ProductFormat.signed(movement.quantityDelta))
                    .font(LumaTheme.titleMD)
                    .foregroundStyle(deltaColor)
                    .monospacedDigit()

                Text("Saldo \(ProductFormat.stock(movement.balanceAfter, unit: unit))")
                    .font(LumaTheme.labelSM)
                    .foregroundStyle(LumaTheme.onSurfaceVariant)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}
