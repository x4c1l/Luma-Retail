import SwiftUI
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
    @State private var isLoading = true
    @State private var isWorking = false
    @State private var showEdit = false
    @State private var showArchiveConfirm = false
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
                    if !product.isActive {
                        archivedNotice
                    } else if product.hasMovements {
                        Text("Satuan dasar tidak bisa diubah karena produk sudah punya riwayat stok.")
                            .font(.caption)
                            .foregroundStyle(LumaTheme.ink.opacity(0.6))
                    }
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
            } else {
                movements = []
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
