import XCTest

/// One straight V1 flow, driven through the real app on a simulator.
///
/// The gallery in `scripts/ci-capture-screens.sh` opens each screen on its own.
/// This test walks the flow a cashier walks, asserts the screen it lands on and
/// attaches a screenshot per step, so a CI run proves the journey end to end
/// instead of proving that fifteen screens can be opened.
///
/// Steps and attachment names (14, matching the screen codes in
/// `docs/v1/planning/screenshot-reference-map.md`):
///
/// 1. `01-welcome`             D01 welcome
/// 2. `02-profil-toko`         D02 profil toko, nama toko terisi
/// 3. `03-pengaturan-awal`     D03 pengaturan awal
/// 4. `04-produk-baru`         D07 tambah produk, nama dan harga terisi
/// 5. `05-katalog`             D06 produk, satu baris
/// 6. `06-terima-stok`         D10 terima stok 10 satuan dasar
/// 7. `07-koreksi-hitung`      D11 koreksi hitung 8 dari 10, selisih -2
/// 8. `08-keranjang`           D14 keranjang, satu baris
/// 9. `09-diskon`              D15 diskon nominal Rp1.000
/// 10. `10-pembayaran`         D16 pembayaran tunai
/// 11. `11-struk`              D17 struk penjualan tersimpan
/// 12. `12-penjualan`          D20 penjualan memuat transaksi baru
/// 13. `13-beranda-ppn-off`    D04 Beranda dari penjualan itu, PPN mati
/// 14. `14-scan-dari-tab`      D12 scanner jual dari tab Scan tengah
///
/// Determinism: `-lumaResetStore` (DEBUG only) removes the owner database
/// before the store opens, so the run always starts at D01. Sample numbers are
/// fixed, no network is used, and the only typing is a short store name plus
/// one product name and one price. The camera permission of step 14 is reset in
/// `setUpWithError` and granted through SpringBoard, so the sheet does not
/// depend on the machine that runs the test.
final class LumaRetailE2ETests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-lumaResetStore",
            "-AppleLocale", "id_ID",
            "-AppleLanguages", "(id)",
        ]
        // Step 14 is the only camera use in the flow. The sheet the simulator
        // shows depends on the machine's TCC state, so start from the known
        // `notDetermined` state and let the step answer it.
        app.resetAuthorizationStatus(for: .camera)
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    func testV1FlowFromWelcomeToSalesList() throws {
        // 1 · D01 Welcome.
        let start = waitFor("welcome-start", "D01 welcome tidak muncul")
        capture("01-welcome")
        start.tap()

        // 2 · D02 Profil toko. Satu field pendek, tanpa spasi.
        let shopName = waitFor("shop-name", "D02 kolom nama toko tidak muncul")
        shopName.tap()
        shopName.typeText("WarungE2E")
        dismissKeyboard()
        capture("02-profil-toko")
        tap("shop-next", "D02 tombol Lanjut tidak muncul")

        // 3 · D03 Pengaturan awal. PPN dibiarkan mati.
        waitFor("onboarding-finish", "D03 tombol Mulai jualan tidak muncul")
        capture("03-pengaturan-awal")
        element("onboarding-finish").tap()

        // 4 · D06 kosong ke D07. Tab shell kapsul (`Navigasi utama`) muncul dulu;
        // container ber-trait `.isTabBar` terekspos sebagai `Other`, sedangkan
        // tiap tab memakai `Button` dengan ID stabil `tab-*`.
        waitForButton("tab-home", "Tab shell tidak muncul setelah onboarding")
        tapButton("tab-products", "D06 tombol tab Produk tidak muncul")
        tap("products-add-empty", "D06 Tambah produk tidak muncul di daftar kosong")

        let nameField = waitFor("product-form-name", "D07 kolom nama produk tidak muncul")
        nameField.tap()
        nameField.typeText("Kopi")
        let priceField = waitFor("product-form-price", "D07 kolom harga jual tidak muncul")
        priceField.tap()
        priceField.typeText("10000")
        dismissKeyboard()
        tapButton("product-form-unit-bungkus", "D07 chip satuan dasar Bungkus tidak muncul")
        XCTAssertTrue(
            app.buttons.matching(identifier: "product-form-unit-bungkus").firstMatch.isSelected,
            "D07 satuan dasar Bungkus tidak terpilih untuk Kopi"
        )
        capture("04-produk-baru")
        tap("product-form-save", "D07 tombol Simpan tidak muncul")

        // 5 · D06 with one row.
        let productRow = waitFor("product-row-Kopi", "D06 baris Kopi tidak muncul setelah disimpan")
        capture("05-katalog")
        productRow.tap()

        // 6 · D08 ke D10. Terima 10 satuan dasar (bungkus).
        waitFor("product-detail-name", "D08 detail produk tidak muncul")
        XCTAssertTrue(
            app.staticTexts["Dasar"].waitForExistence(timeout: 10),
            "D08 daftar satuan produk belum selesai dimuat sebelum membuka D10"
        )
        tap("product-receive-stock", "D08 tombol Terima stok tidak muncul")
        waitForButton("stock-receipt-unit-bungkus", "D10 pil satuan masuk Bungkus tidak muncul")
        let received = waitFor("stock-receipt-quantity", "D10 kolom jumlah tidak muncul")
        received.tap()
        received.typeText("10")
        dismissKeyboard()
        capture("06-terima-stok")
        tap("stock-receipt-save", "D10 tombol Simpan tidak muncul")

        // 7 · D08 ke D11. Hitung 8 dari saldo sistem 10 bungkus, selisih −2 bungkus.
        XCTAssertTrue(
            app.staticTexts["Dasar"].waitForExistence(timeout: 10),
            "D08 detail produk belum siap sebelum membuka D11"
        )
        tap("product-correct-stock", "D08 tombol Koreksi stok tidak muncul")
        let systemStock = waitFor("stock-count-system", "D11 saldo sistem tidak muncul")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "10 bungkus"), object: systemStock)],
                timeout: 10
            ),
            .completed,
            "D11 saldo sistem Kopi bukan 10 bungkus: \(systemStock.label)"
        )
        let counted = waitFor("stock-count-field", "D11 kolom hasil hitung tidak muncul")
        counted.tap()
        counted.typeText("8")
        // The difference banner appears from the count alone, before any reason.
        let diffBanner = waitFor("stock-count-difference", "D11 baris selisih tidak muncul")
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                self.voiceOverLabel(of: diffBanner).contains("−2 bungkus")
            },
            "D11 selisih koreksi tidak memuat −2 bungkus: \(voiceOverLabel(of: diffBanner))"
        )
        // The reason card sits below the decimal pad, so close the keyboard
        // with the header Selesai pill first (this also proves the control);
        // tapping the note straight from the pad risks hitting the keyboard.
        tap("stock-count-done", "D11 pil Selesai keyboard tidak muncul")
        let reason = waitFor("stock-count-reason", "D11 kolom alasan tidak muncul")
        reason.tap()
        reason.typeText("Rusak")
        dismissKeyboard()
        waitFor("stock-count-difference", "D11 baris selisih tidak muncul")
        capture("07-koreksi-hitung")
        tap("stock-count-save", "D11 tombol Simpan tidak muncul")

        // 8 · Verifikasi D08 & D06 pascakoreksi (stok 10 -> hitung 8: riwayat delta −2,
        // saldo akhir +8 bungkus tanpa penanda stok minus), lalu lanjut D20 ke D14.
        _ = waitFor("product-detail-name", "D08 tidak kembali setelah koreksi stok")
        let detailBalance = waitFor("product-detail-balance", "D08 saldo produk tidak muncul setelah koreksi stok")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "8 bungkus"), object: detailBalance)],
                timeout: 10
            ),
            .completed,
            "D08 saldo Kopi pascakoreksi bukan 8 bungkus: \(detailBalance.label)"
        )
        XCTAssertFalse(
            element("product-detail-stock-negative").exists,
            "D08 tidak boleh menampilkan badge Stok minus untuk saldo +8 bungkus"
        )
        let countMovementRow = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
                "Koreksi · Rusak",
                "−2",
                "Saldo 8 bungkus"
            )
        ).firstMatch
        XCTAssertTrue(
            countMovementRow.waitForExistence(timeout: 10),
            "D08 riwayat mutasi koreksi −2 (Koreksi · Rusak, Saldo 8 bungkus) tidak muncul"
        )
        let receiptMovementRow = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
                "Stok masuk",
                "+10",
                "Saldo 10 bungkus"
            )
        ).firstMatch
        XCTAssertTrue(
            receiptMovementRow.waitForExistence(timeout: 10),
            "D08 riwayat mutasi stok masuk +10 (Saldo 10 bungkus) hilang setelah koreksi"
        )

        tapButton("product-detail-back", "D08 tombol Kembali ke Produk tidak muncul")
        let kopiRow = waitFor("product-row-Kopi", "D06 baris Kopi tidak muncul setelah koreksi")
        XCTAssertTrue(
            waitUntil(timeout: 10) {
                self.voiceOverLabel(of: kopiRow).contains("stok 8 bungkus")
            },
            "D06 label baris Kopi tidak memuat saldo akhir stok 8 bungkus: \(voiceOverLabel(of: kopiRow))"
        )
        let kopiRowLabel = voiceOverLabel(of: kopiRow)
        XCTAssertFalse(
            kopiRowLabel.lowercased().contains("stok minus"),
            "D06 baris Kopi bersaldo +8 bungkus tidak boleh menandai stok minus: \(kopiRowLabel)"
        )
        XCTAssertFalse(
            element("product-stock-negative").exists,
            "D06 badge product-stock-negative tidak boleh muncul saat saldo +8 bungkus"
        )
        let negativeFilterChip = waitForButton("products-filter-negativeStock", "D06 filter Stok minus tidak muncul")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Stok minus (0)"), object: negativeFilterChip)],
                timeout: 10
            ),
            .completed,
            "D06 hitungan filter Stok minus harus 0 saat saldo Kopi +8 bungkus: \(negativeFilterChip.label)"
        )

        tapButton("tab-sales", "D20 tombol tab Penjualan tidak muncul")
        tap("sales-quick-sale", "D20 tombol Jual Cepat tidak muncul")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 30), "D14 kolom cari tidak muncul")
        search.tap()
        search.typeText("Kopi")
        dismissKeyboard()
        tap("cart-add-Kopi", "D14 tombol Tambah untuk Kopi tidak muncul")
        waitFor("cart-total", "D14 total keranjang tidak muncul")
        capture("08-keranjang")
        dismissCartSearch(search)
        waitFor("cart-total", "D14 total keranjang hilang setelah pencarian ditutup")
        XCTAssertNotEqual(
            app.searchFields.firstMatch.value as? String,
            "Kopi",
            "D14 kolom cari masih berisi Kopi, toolbar Diskon tetap tersembunyi"
        )

        // 9 · D15. Diskon nominal Rp1.000.
        tapButton("cart-discount-open", "D14 tombol Diskon tidak muncul")
        let kind = waitFor("discount-kind", "D15 pilihan jenis diskon tidak muncul")
        let rupiah = kind.buttons["Rp"]
        XCTAssertTrue(rupiah.waitForExistence(timeout: 10), "D15 pilihan Rp tidak muncul")
        rupiah.tap()
        let amount = waitFor("discount-amount", "D15 kolom diskon tidak muncul")
        amount.tap()
        amount.typeText("1000")
        dismissKeyboard()
        waitFor("discount-preview", "D15 pratinjau total tidak muncul")
        capture("09-diskon")
        tap("discount-save", "D15 tombol Simpan tidak muncul")

        // 10 · D16. Tunai, metode bawaan.
        tapButton("cart-pay", "D14 tombol Lanjut bayar tidak muncul")
        waitFor("payment-total", "D16 total dibayar tidak muncul")
        capture("10-pembayaran")
        tap("payment-save", "D16 tombol Simpan penjualan tunai tidak muncul")
        waitFor("payment-reference", "D16 penjualan tidak tersimpan")
        tap("payment-open-receipt", "D16 tombol Lihat struk tidak muncul")

        // 11 · D17. Struk penjualan yang baru disimpan.
        waitFor("receipt-reference", "D17 struk tidak muncul")
        capture("11-struk")
        tapUniqueToolbar("receipt-close", "D17 tombol Tutup tidak muncul")

        // 12 · D20. Struk menutup D16, keranjang ditutup, daftar memuat penjualan.
        tapUniqueToolbar("cart-close", "D14 tombol Tutup keranjang tidak muncul")
        let saved = waitFor("sales-row", "D20 daftar penjualan tidak memuat penjualan baru")
        XCTAssertTrue(saved.isHittable, "D20 baris penjualan tidak bisa diketuk")
        capture("12-penjualan")

        // 13 · D04 on the shop this run created. D03 left PPN off, so the hero
        // states the plain total, no PPN line appears, and the profit estimate
        // still shows with its own note (Patra's D04 PPN-off rule, RPT-02).
        tapButton("tab-home", "D04 tombol tab Beranda tidak muncul setelah penjualan")
        let net = waitFor("summary-net", "D04 ringkasan penjualan hari ini tidak muncul")
        let netLoaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Total penjualan Rp9.000"),
            object: net
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [netLoaded], timeout: 30),
            .completed,
            "D04 total penjualan tidak memuat penjualan Rp9.000 tanpa kualifikasi PPN"
        )
        XCTAssertFalse(
            app.staticTexts["Total penjualan · sebelum PPN"].exists,
            "D04 label total masih menyebut PPN walau PPN toko mati"
        )
        XCTAssertFalse(
            element("summary-tax-note").exists,
            "D04 menampilkan baris PPN walau tidak ada selisih PPN"
        )
        let profit = waitFor("summary-profit", "D04 estimasi laba kotor tidak muncul")
        XCTAssertTrue(
            profit.label.hasPrefix("Estimasi laba kotor"),
            "D04 estimasi laba kotor tidak berlabel PRD: \(profit.label)"
        )
        let profitNote = waitFor(
            "summary-profit-note",
            "D04 catatan laba kotor tidak muncul"
        )
        XCTAssertEqual(
            profitNote.label,
            "Harga modal belum tercatat.",
            "D04 tidak menyebut harga modal yang belum tercatat"
        )
        capture("13-beranda-ppn-off")

        // 14 · D12 from the center Scan capsule, then back to the same tab. The
        // simulator has no camera; this proves the tab opens the sale scanner
        // and that closing it returns to Beranda.
        tapButton("tab-scan", "D12 tombol Scan tengah tidak muncul")
        grantCameraPermissionIfAsked()
        waitFor("scan-preview", "D12 layar scan tidak terbuka dari tab tengah")
        let scanMode = waitFor("scan-mode-title", "D12 judul mode scan tidak muncul")
        XCTAssertEqual(scanMode.label, "Scan untuk jual", "D12 tidak membuka mode jual")
        capture("14-scan-dari-tab")
        tapButton("scan-close", "D12 tombol Tutup scanner tidak muncul")
        waitFor("summary-net", "D12 tidak kembali ke Beranda setelah scanner ditutup")
        XCTAssertTrue(
            app.buttons.matching(identifier: "tab-home").firstMatch.isSelected,
            "D12 Beranda tidak aktif setelah scanner ditutup"
        )
    }

    /// Targeted interactive proof for D03 PPN ON + decimal pad + in-app `Selesai`
    /// without altering the 14-step PPN-OFF/Scan E2E flow or adding exported PNG
    /// attachments (collector expectation stays 23 gallery / 14 E2E).
    func testD03InteractivePPNOnAndDoneFlow() throws {
        let start = waitFor("welcome-start", "D01 welcome tidak muncul")
        start.tap()

        let shopName = waitFor("shop-name", "D02 kolom nama toko tidak muncul")
        shopName.tap()
        shopName.typeText("WarungPPN")
        dismissKeyboard()
        tap("shop-next", "D02 tombol Lanjut tidak muncul")

        // Default D03 (`session.draft.ppnEnabled == false`): `Tidak pakai` aktif,
        // kedua kartu pilihan + `Mulai jualan` hittable, dan blok tarif PPN absen.
        // Cek memakai keberadaan/ketiadaan `onboarding-ppn-rate` yang dikontrol
        // boolean `session.draft.ppnEnabled` yang sama (bukan `ppnYes.isSelected`,
        // karena SF Symbol `checkmark.seal` di dalam tombol mewariskan trait
        // `.isSelected` pada iOS 26 sekalipun kartu belum dipilih).
        let finishInitial = waitForButton("onboarding-finish", "D03 tombol Mulai jualan tidak muncul")
        XCTAssertTrue(finishInitial.isHittable, "D03 tombol Mulai jualan tidak hittable di state awal")
        let ppnYes = waitForButton("onboarding-ppn-yes", "D03 kartu Ya, pakai PPN tidak muncul")
        let ppnNo = waitForButton("onboarding-ppn-no", "D03 kartu Tidak pakai tidak muncul")
        XCTAssertTrue(ppnYes.isHittable, "D03 kartu Ya, pakai PPN tidak hittable")
        XCTAssertTrue(ppnNo.isHittable, "D03 kartu Tidak pakai tidak hittable")
        XCTAssertFalse(
            element("onboarding-ppn-rate").exists,
            "D03 kolom Tarif PPN seharusnya absen sebelum Ya, pakai PPN diketuk"
        )
        XCTAssertFalse(
            element("onboarding-ppn-percent-unit").exists,
            "D03 simbol % seharusnya absen sebelum Ya, pakai PPN diketuk"
        )
        XCTAssertFalse(
            element("onboarding-ppn-helper").exists,
            "D03 teks bantu PPN seharusnya absen sebelum Ya, pakai PPN diketuk"
        )
        XCTAssertFalse(
            element("onboarding-ppn-done").exists,
            "D03 pil Selesai seharusnya absen sebelum kolom tarif fokus"
        )
        XCTAssertFalse(
            element("onboarding-ppn-error").exists,
            "D03 pesan error PPN seharusnya tidak tampil di state awal"
        )

        // 1 · Ketuk `Ya, pakai PPN` -> `session.draft.ppnEnabled` menjadi true,
        // kartu Tarif PPN muncul dengan nilai bawaan 11 beserta `%` dan helper.
        ppnYes.tap()
        let rateField = waitFor("onboarding-ppn-rate", "D03 kolom Tarif PPN tidak muncul saat PPN aktif")
        let defaultRatePredicate = NSPredicate(format: "value == %@", "11")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: defaultRatePredicate, object: rateField)],
                timeout: 5
            ),
            .completed,
            "D03 tarif PPN bawaan bukan 11: \(String(describing: rateField.value))"
        )
        let percentUnit = waitFor("onboarding-ppn-percent-unit", "D03 simbol % tidak ditemukan")
        let helperText = waitFor("onboarding-ppn-helper", "D03 teks bantu diskon sebelum PPN tidak ditemukan")
        XCTAssertFalse(
            element("onboarding-ppn-error").exists,
            "D03 pesan error PPN muncul padahal tarif bawaan 11 sah"
        )

        // 2 · Fokus field tarif -> pil Selesai muncul, footer sembunyi, 150 invalid, 11 valid.
        let hittablePredicate = NSPredicate(format: "isHittable == true")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittablePredicate, object: rateField)], timeout: 5),
            .completed,
            "D03 kolom Tarif PPN tidak hittable saat PPN aktif"
        )
        rateField.tap()
        let doneButton = waitForButton(
            "onboarding-ppn-done",
            "D03 tombol Selesai aplikasi tidak muncul saat kolom tarif fokus"
        )
        let absentPredicate = NSPredicate(format: "exists == false")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: element("onboarding-finish"))],
                timeout: 15
            ),
            .completed,
            "D03 tombol Mulai jualan masih tampil saat kolom tarif sedang fokus"
        )

        rateField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        rateField.typeText("150")
        let errorBanner = waitFor("onboarding-ppn-error", "D03 pesan validasi tarif PPN di luar batas tidak muncul")
        XCTAssertFalse(errorBanner.label.isEmpty, "D03 pesan validasi tarif PPN kosong")

        rateField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6))
        rateField.typeText("11")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: defaultRatePredicate, object: rateField)],
                timeout: 5
            ),
            .completed,
            "D03 kolom Tarif PPN tidak bernilai 11: \(String(describing: rateField.value))"
        )
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: element("onboarding-ppn-error"))],
                timeout: 5
            ),
            .completed,
            "D03 pesan error PPN tidak hilang setelah diisi 11"
        )

        // 3 · Pastikan keterbacaan & hitbox Selesai (>= 44 pt), tidak menimpa %/field/helper,
        // serta field + % + teks bantu berada di atas keyboard.
        XCTAssertTrue(doneButton.isHittable, "D03 tombol Selesai tidak bisa diketuk")
        XCTAssertGreaterThanOrEqual(
            doneButton.frame.width,
            43.5,
            "D03 lebar hitbox Selesai kurang dari 44 pt: \(doneButton.frame)"
        )
        XCTAssertGreaterThanOrEqual(
            doneButton.frame.height,
            43.5,
            "D03 tinggi hitbox Selesai kurang dari 44 pt: \(doneButton.frame)"
        )
        XCTAssertGreaterThan(percentUnit.frame.width, 0, "D03 simbol % memiliki frame kosong")
        XCTAssertGreaterThan(helperText.frame.height, 0, "D03 teks bantu PPN memiliki frame kosong")
        XCTAssertFalse(
            doneButton.frame.intersects(percentUnit.frame),
            "D03 tombol Selesai masih menimpa simbol %: done=\(doneButton.frame), percent=\(percentUnit.frame)"
        )
        XCTAssertFalse(
            doneButton.frame.intersects(rateField.frame),
            "D03 tombol Selesai menimpa kolom tarif PPN: done=\(doneButton.frame), field=\(rateField.frame)"
        )
        XCTAssertFalse(
            doneButton.frame.intersects(helperText.frame),
            "D03 tombol Selesai menimpa teks bantu PPN: done=\(doneButton.frame), helper=\(helperText.frame)"
        )

        let keyboard = app.keyboards.firstMatch
        let keyboardWasVisible = keyboard.waitForExistence(timeout: 5) && keyboard.frame.height > 0
        if keyboardWasVisible {
            _ = waitUntil(timeout: 5) {
                guard keyboard.exists, rateField.exists, percentUnit.exists, helperText.exists else {
                    return false
                }
                let kbMinY = keyboard.frame.minY
                return kbMinY > 0
                    && rateField.frame.maxY < kbMinY
                    && percentUnit.frame.maxY < kbMinY
                    && helperText.frame.maxY < kbMinY
            }
            XCTAssertLessThan(
                rateField.frame.maxY,
                keyboard.frame.minY,
                "D03 kolom Tarif PPN tertutup keyboard: field.maxY=\(rateField.frame.maxY), keyboard.minY=\(keyboard.frame.minY)"
            )
            XCTAssertLessThan(
                percentUnit.frame.maxY,
                keyboard.frame.minY,
                "D03 simbol % tertutup keyboard: percent.maxY=\(percentUnit.frame.maxY), keyboard.minY=\(keyboard.frame.minY)"
            )
            XCTAssertLessThan(
                helperText.frame.maxY,
                keyboard.frame.minY,
                "D03 teks bantu PPN tertutup keyboard: helper.maxY=\(helperText.frame.maxY), keyboard.minY=\(keyboard.frame.minY)"
            )
        }

        // 4 · Ketuk Selesai -> pil Selesai hilang, keyboard turun, CTA Mulai jualan kembali, masuk Beranda.
        tapButton("onboarding-ppn-done", "D03 tombol Selesai gagal diketuk")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: doneButton)], timeout: 5),
            .completed,
            "D03 tombol Selesai masih tampil setelah fokus ditutup"
        )
        if keyboardWasVisible {
            let keyboardDismissed = NSPredicate(format: "exists == false OR isHittable == false")
            XCTAssertEqual(
                XCTWaiter.wait(
                    for: [XCTNSPredicateExpectation(predicate: keyboardDismissed, object: keyboard)],
                    timeout: 10
                ),
                .completed,
                "D03 keyboard belum turun setelah ketuk Selesai"
            )
        }

        let finishCTA = waitForButton("onboarding-finish", "D03 CTA Mulai jualan tidak tampil kembali setelah Selesai")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittablePredicate, object: finishCTA)], timeout: 5),
            .completed,
            "D03 CTA Mulai jualan tidak hittable setelah keyboard ditutup"
        )
        finishCTA.tap()

        waitForButton("tab-home", "Beranda tidak terbuka setelah menyelesaikan onboarding dengan PPN 11%")
        _ = waitFor("home-cart-pill", "D04 pil keranjang Beranda tidak muncul setelah onboarding PPN 11%")
        XCTAssertTrue(
            app.staticTexts["WarungPPN"].waitForExistence(timeout: 10),
            "D04 Beranda tidak menampilkan nama toko WarungPPN"
        )
    }

    /// Isolated verification for genuine negative stock (`balance < 0`) without
    /// adding `capture(...)` attachments (collector expectation stays 23 gallery / 14 E2E):
    /// creates `Roti` at 0 bungkus, sells 1 bungkus so balance becomes `-1 bungkus`, and proves
    /// D06 `ProductRow` combined VoiceOver `"stok minus"` marker, `Stok minus (1)`
    /// filter, and D08 `-1 bungkus` balance + `Penjualan` `−1` movement history.
    func testNegativeStockSemanticMarkerAndHistoryFlow() throws {
        let start = waitFor("welcome-start", "D01 welcome tidak muncul")
        start.tap()

        let shopName = waitFor("shop-name", "D02 kolom nama toko tidak muncul")
        shopName.tap()
        shopName.typeText("WarungMinus")
        dismissKeyboard()
        tap("shop-next", "D02 tombol Lanjut tidak muncul")

        _ = waitFor("onboarding-finish", "D03 tombol Mulai jualan tidak muncul")
        element("onboarding-finish").tap()

        waitForButton("tab-home", "Tab shell tidak muncul setelah onboarding")
        tapButton("tab-products", "D06 tombol tab Produk tidak muncul")
        tap("products-add-empty", "D06 Tambah produk tidak muncul di daftar kosong")

        let nameField = waitFor("product-form-name", "D07 kolom nama produk tidak muncul")
        nameField.tap()
        nameField.typeText("Roti")
        let priceField = waitFor("product-form-price", "D07 kolom harga jual tidak muncul")
        priceField.tap()
        priceField.typeText("5000")
        dismissKeyboard()
        tapButton("product-form-unit-bungkus", "D07 chip satuan dasar Bungkus tidak muncul")
        XCTAssertTrue(
            app.buttons.matching(identifier: "product-form-unit-bungkus").firstMatch.isSelected,
            "D07 satuan dasar Bungkus tidak terpilih untuk Roti"
        )
        tap("product-form-save", "D07 tombol Simpan tidak muncul")

        let initialRow = waitFor("product-row-Roti", "D06 baris Roti tidak muncul setelah disimpan")
        XCTAssertTrue(
            waitUntil(timeout: 10) {
                self.voiceOverLabel(of: initialRow).contains("stok 0 bungkus")
            },
            "D06 baris Roti awal bukan stok 0 bungkus: \(voiceOverLabel(of: initialRow))"
        )
        XCTAssertFalse(
            voiceOverLabel(of: initialRow).lowercased().contains("stok minus"),
            "D06 saldo 0 bungkus tidak boleh ditandai stok minus: \(voiceOverLabel(of: initialRow))"
        )

        // Sell 1 bungkus from 0 bungkus -> real stock balance drops to -1 bungkus.
        tapButton("tab-sales", "D20 tombol tab Penjualan tidak muncul")
        tap("sales-quick-sale", "D20 tombol Jual Cepat tidak muncul")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 30), "D14 kolom cari tidak muncul")
        search.tap()
        search.typeText("Roti")
        dismissKeyboard()
        tap("cart-add-Roti", "D14 tombol Tambah untuk Roti tidak muncul")
        _ = waitFor("cart-total", "D14 total keranjang tidak muncul")
        dismissCartSearch(search)
        _ = waitFor("cart-total", "D14 total keranjang hilang setelah pencarian ditutup")

        tapButton("cart-pay", "D14 tombol Lanjut bayar tidak muncul")
        _ = waitFor("payment-total", "D16 total dibayar tidak muncul")
        tap("payment-save", "D16 tombol Simpan penjualan tunai tidak muncul")
        _ = waitFor("payment-reference", "D16 penjualan tidak tersimpan")
        tap("payment-open-receipt", "D16 tombol Lihat struk tidak muncul")
        _ = waitFor("receipt-reference", "D17 struk tidak muncul")
        tapUniqueToolbar("receipt-close", "D17 tombol Tutup tidak muncul")
        tapUniqueToolbar("cart-close", "D14 tombol Tutup keranjang tidak muncul")
        _ = waitFor("sales-row", "D20 daftar penjualan tidak memuat penjualan Roti")

        // Verify D06 combined VoiceOver negative-stock marker and filter on -1 bungkus.
        tapButton("tab-products", "D06 tombol tab Produk tidak muncul pascapenjualan")
        let rotiRow = waitFor("product-row-Roti", "D06 baris Roti tidak muncul pascapenjualan")
        XCTAssertTrue(
            waitUntil(timeout: 10) {
                let label = self.voiceOverLabel(of: rotiRow)
                return label.contains("stok -1 bungkus") && label.contains("stok minus")
            },
            "D06 baris Roti bersaldo -1 bungkus tidak menandai stok minus: \(voiceOverLabel(of: rotiRow))"
        )
        let negativeFilterChip = waitForButton("products-filter-negativeStock", "D06 filter Stok minus tidak muncul")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Stok minus (1)"), object: negativeFilterChip)],
                timeout: 10
            ),
            .completed,
            "D06 hitungan filter Stok minus tidak menjadi 1: \(negativeFilterChip.label)"
        )
        tapButton("products-filter-negativeStock", "D06 filter Stok minus gagal diketuk")
        let filteredRotiRow = waitFor("product-row-Roti", "D06 baris Roti hilang pada filter Stok minus")
        filteredRotiRow.tap()

        // Verify D08 detail balance, negative badge, and sale movement delta −1.
        _ = waitFor("product-detail-name", "D08 detail Roti tidak terbuka dari filter Stok minus")
        let detailBalance = waitFor("product-detail-balance", "D08 saldo Roti tidak muncul")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "-1 bungkus"), object: detailBalance)],
                timeout: 10
            ),
            .completed,
            "D08 saldo Roti bukan -1 bungkus: \(detailBalance.label)"
        )
        _ = waitFor("product-detail-stock-negative", "D08 badge Stok minus tidak muncul untuk saldo -1 bungkus")
        let saleMovementRow = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
                "Penjualan",
                "−1",
                "Saldo -1 bungkus"
            )
        ).firstMatch
        XCTAssertTrue(
            saleMovementRow.waitForExistence(timeout: 10),
            "D08 riwayat penjualan −1 (Saldo -1 bungkus) tidak muncul"
        )
    }

    /// Synthetic end-to-end verification for the five Batch 2 interactive blocks
    /// flagged outside the standard V1 checkout/negative-stock flows, without
    /// adding `capture(...)` PNG attachments (collector contract stays 23 gallery / 14 E2E):
    /// 1. D06 barcode search (`0089988662014`), empty-search state, and `Arsip` filter
    /// 2. D07 `Edit` mode, movement-locked base unit notice, and leading-zero barcode round-trip
    /// 3. D08 archive + confirmation -> archived state -> restore, plus `product-add-unit` navigation
    /// 4. D09 create/edit unit with live `1 Dus = 40 bungkus` preview and invalid/duplicate rejections
    /// 5. D10 save `1 Dus` receipt from balance `28` to `68 bungkus` and verify `+40` (`Saldo 68 bungkus`) history
    func testBatch2CatalogEditArchiveUnitAndCaseReceiptFlow() throws {
        let leadingZeroBarcode = "0089988662014"
        let lockedMissBarcodeQuery = leadingZeroBarcode + "7"
        let unmatchedQuery = "7777777777777"
        let absentPredicate = NSPredicate(format: "exists == false")

        // Onboarding -> Tab Produk -> buat Mi Goreng tanpa barcode, lalu isi stok dasar 28 bungkus.
        let start = waitFor("welcome-start", "D01 welcome tidak muncul")
        start.tap()

        let shopName = waitFor("shop-name", "D02 kolom nama toko tidak muncul")
        shopName.tap()
        shopName.typeText("WarungB2")
        dismissKeyboard()
        tap("shop-next", "D02 tombol Lanjut tidak muncul")

        _ = waitFor("onboarding-finish", "D03 tombol Mulai jualan tidak muncul")
        element("onboarding-finish").tap()

        waitForButton("tab-home", "Tab shell tidak muncul setelah onboarding")
        tapButton("tab-products", "D06 tombol tab Produk tidak muncul")
        tap("products-add-empty", "D06 Tambah produk tidak muncul di daftar kosong")

        let createName = waitFor("product-form-name", "D07 kolom nama produk tidak muncul")
        createName.tap()
        createName.typeText("Mi Goreng")
        let createPrice = waitFor("product-form-price", "D07 kolom harga jual tidak muncul")
        createPrice.tap()
        createPrice.typeText("3500")
        dismissKeyboard()
        tapButton("product-form-unit-bungkus", "D07 chip satuan dasar Bungkus tidak muncul")
        XCTAssertTrue(
            app.buttons.matching(identifier: "product-form-unit-bungkus").firstMatch.isSelected,
            "D07 satuan dasar Bungkus tidak terpilih untuk Mi Goreng"
        )
        tapButton("product-form-save", "D07 tombol Simpan produk tidak muncul")

        let createdRow = waitFor("product-row-Mi Goreng", "D06 baris Mi Goreng tidak muncul setelah disimpan")
        createdRow.tap()

        _ = waitFor("product-detail-name", "D08 detail Mi Goreng tidak muncul")
        XCTAssertTrue(
            app.staticTexts["Dasar"].waitForExistence(timeout: 10),
            "D08 daftar satuan belum siap sebelum mengisi saldo awal 28 bungkus"
        )
        tap("product-receive-stock", "D08 tombol Tambah stok tidak muncul")
        waitForButton("stock-receipt-unit-bungkus", "D10 pil satuan masuk Bungkus tidak muncul")
        let baseReceiptQty = waitFor("stock-receipt-quantity", "D10 kolom jumlah masuk tidak muncul")
        baseReceiptQty.tap()
        baseReceiptQty.typeText("28")
        tapButton("stock-receipt-done", "D10 tombol Selesai tidak muncul saat isi 28 bungkus")
        let basePreview = waitFor("stock-receipt-preview", "D10 pratinjau 28 bungkus tidak muncul")
        waitLabel(
            basePreview,
            equals: "0 + 28 = 28 bungkus",
            "D10 pratinjau stok masuk dasar bukan '0 + 28 = 28 bungkus'"
        )
        tapButton("stock-receipt-save", "D10 tombol Simpan stok masuk 28 bungkus tidak muncul")

        let balanceAfterBase = waitFor("product-detail-balance", "D08 saldo tidak muncul setelah terima 28 bungkus")
        waitLabel(
            balanceAfterBase,
            equals: "28 bungkus",
            "D08 saldo Mi Goreng sebelum skenario Dus bukan 28 bungkus",
            timeout: 10
        )

        // BLOK 2 · D07 Mode Edit: state invalid barcode berspasi + state valid round-trip barcode berawalan nol.
        tapButton("product-detail-edit", "D08 tombol Edit produk tidak muncul")
        XCTAssertTrue(
            app.staticTexts["Edit Produk"].waitForExistence(timeout: 10),
            "D07 judul Edit Produk tidak muncul"
        )
        XCTAssertTrue(app.staticTexts["Edit"].exists, "D07 badge mode Edit tidak tampil")
        XCTAssertFalse(app.staticTexts["Baru"].exists, "D07 mode Edit tidak boleh menampilkan badge Baru")

        let editName = waitFor("product-form-name", "D07 Edit kolom nama produk tidak muncul")
        waitValue(editName, equals: "Mi Goreng", "D07 Edit prefill nama tidak cocok")
        let editPrice = waitFor("product-form-price", "D07 Edit kolom harga jual tidak muncul")
        waitValue(editPrice, equals: "3.500", "D07 Edit prefill harga berformat titik ribuan tidak cocok")
        XCTAssertTrue(
            app.staticTexts["Tidak bisa diubah karena produk sudah punya riwayat stok."].exists,
            "D07 Edit catatan kunci satuan dasar saat sudah ada mutasi tidak tampil"
        )

        let editBarcode = waitFor("product-form-barcode", "D07 Edit kolom kode barcode tidak muncul")
        revealAndTap(editBarcode, "D07 Edit kolom barcode tidak bisa diketuk")
        _ = waitForButton("product-form-done", "D07 Edit pil Selesai tidak muncul saat kolom barcode fokus")
        editBarcode.typeText("0089 2014")
        waitValue(editBarcode, equals: "0089 2014", "D07 Edit nilai barcode berspasi tidak cocok")
        tapButton("product-form-done", "D07 Edit pil Selesai gagal diketuk pada uji barcode berspasi")
        tapButton("product-form-save", "D07 Edit tombol Simpan produk tidak muncul pada uji barcode berspasi")
        let invalidBarcodeBanner = app.staticTexts["Barcode tidak boleh mengandung spasi."]
        XCTAssertTrue(
            invalidBarcodeBanner.waitForExistence(timeout: 5),
            "D07 Edit pesan penolakan barcode berspasi tidak muncul"
        )
        if !invalidBarcodeBanner.isHittable {
            swipeDownToward(editName)
        }
        captureState("01-d07-edit-invalid-barcode")

        replaceText(in: editBarcode, with: leadingZeroBarcode, deleteCount: 16)
        tapButton("product-form-done", "D07 Edit pil Selesai gagal diketuk")

        let detailsToggle = waitForButton("product-form-details-toggle", "D07 Edit toggle Detail lainnya tidak muncul")
        scrollToTap(detailsToggle, "D07 Edit toggle Detail lainnya belum hittable")
        let emptyUnitsNote = app.staticTexts["Belum ada satuan lain. Produk dijual dalam bungkus."]
        XCTAssertTrue(
            emptyUnitsNote.waitForExistence(timeout: 5),
            "D07 Edit ekspansi Detail lainnya tidak menampilkan seksi Satuan lain"
        )
        let saveFooterButton = waitForButton("product-form-save", "D07 Edit tombol Simpan produk tidak muncul")
        scrollSheetUntilBothVisible(
            primary: emptyUnitsNote,
            secondaryField: editBarcode,
            expectedFieldValue: leadingZeroBarcode,
            bottomObstruction: saveFooterButton,
            "D07 Edit gagal menampilkan teks Satuan lain kosong dan barcode 0089988662014 bersamaan di viewport"
        )
        captureState("02-d07-edit-leading-zero")
        tapButton("product-form-save", "D07 Edit tombol Simpan produk tidak muncul setelah keyboard ditutup")

        _ = waitFor("product-detail-name", "D08 tidak kembali setelah simpan Edit")
        XCTAssertTrue(
            app.staticTexts[leadingZeroBarcode].waitForExistence(timeout: 10),
            "D08 hero produk tidak menampilkan barcode berawalan nol \(leadingZeroBarcode) secara utuh"
        )

        // Buka ulang D07 Edit untuk memastikan pembacaan balik dari SQLite menjaga nol di depan.
        tapButton("product-detail-edit", "D08 tombol Edit tidak muncul untuk verifikasi round-trip barcode")
        XCTAssertTrue(
            app.staticTexts["Edit Produk"].waitForExistence(timeout: 10),
            "D07 Edit tidak terbuka ulang saat cek round-trip barcode"
        )
        let roundTripBarcode = waitFor("product-form-barcode", "D07 Edit kolom barcode tidak muncul saat round-trip")
        waitValue(
            roundTripBarcode,
            equals: leadingZeroBarcode,
            "D07 Edit round-trip memotong nol awal pada barcode"
        )
        tapLabelButton("Tutup form produk", "D07 Edit tombol tutup form tidak muncul")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: app.staticTexts["Edit Produk"])],
                timeout: 10
            ),
            .completed,
            "D07 Edit belum tertutup setelah ketuk Tutup form produk"
        )

        // BLOK 3A & BLOK 1A · D08 Arsipkan produk -> D06 filter Aktif kosong -> D06 filter Arsip -> D08 state Arsip & Pulihkan -> D06 Arsip kosong.
        let archiveButton = waitForButton("product-detail-archive", "D08 tombol Arsipkan produk tidak muncul")
        scrollToTap(archiveButton, "D08 tombol Arsipkan produk belum hittable di atas tab bar")
        tapLabelButton("Arsipkan", "D08 tombol konfirmasi Arsipkan tidak muncul")

        let activeFilterChip = waitForButton("products-filter-active", "D06 chip filter Aktif tidak muncul setelah arsip")
        waitLabel(
            activeFilterChip,
            equals: "Aktif (0)",
            "D06 hitungan chip Aktif tidak turun menjadi 0 setelah Mi Goreng diarsipkan",
            timeout: 10
        )
        let archivedFilterChip = waitForButton("products-filter-archived", "D06 chip filter Arsip tidak muncul")
        waitLabel(
            archivedFilterChip,
            equals: "Arsip (1)",
            "D06 hitungan chip Arsip tidak naik menjadi 1 setelah Mi Goreng diarsipkan",
            timeout: 10
        )
        XCTAssertTrue(
            app.staticTexts["Belum ada produk"].waitForExistence(timeout: 5),
            "D06 daftar Aktif kosong tidak menampilkan 'Belum ada produk' saat semua produk diarsipkan"
        )
        captureState("03-d06-active-empty-after-archive")

        tapButton("products-filter-archived", "D06 chip filter Arsip gagal diketuk")
        XCTAssertTrue(
            app.buttons.matching(identifier: "products-filter-archived").firstMatch.isSelected,
            "D06 chip filter Arsip tidak bertanda isSelected setelah diketuk"
        )
        let archivedRow = waitFor("product-row-Mi Goreng", "D06 baris Mi Goreng tidak muncul pada filter Arsip")
        XCTAssertTrue(
            waitUntil(timeout: 10) {
                let label = self.voiceOverLabel(of: archivedRow)
                return label.contains("diarsipkan") && label.contains("stok 28 bungkus")
            },
            "D06 label baris Mi Goreng pada filter Arsip tidak memuat 'diarsipkan' dan 'stok 28 bungkus': \(voiceOverLabel(of: archivedRow))"
        )
        captureState("04-d06-archived-list")
        archivedRow.tap()

        _ = waitFor("product-detail-name", "D08 detail Mi Goreng tidak terbuka dari filter Arsip")
        let archivedBanner = app.staticTexts["Produk ini sedang diarsipkan dan tidak muncul di kasir."]
        XCTAssertTrue(
            archivedBanner.waitForExistence(timeout: 10),
            "D08 banner produk diarsipkan tidak muncul"
        )
        XCTAssertTrue(app.staticTexts["Diarsipkan"].exists, "D08 badge Diarsipkan di kartu hero tidak tampil")
        XCTAssertFalse(
            element("product-detail-edit").exists,
            "D08 tombol Edit seharusnya tersembunyi saat produk sedang diarsipkan"
        )
        XCTAssertFalse(
            element("product-add-unit").exists,
            "D08 tombol Satuan lain seharusnya tersembunyi saat produk sedang diarsipkan"
        )
        captureState("05-d08-archived-locked")

        let restoreButton = waitForButton("product-detail-restore", "D08 tombol Pulihkan produk tidak muncul")
        scrollToTap(restoreButton, "D08 tombol Pulihkan produk belum hittable di atas tab bar")

        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: archivedBanner)], timeout: 10),
            .completed,
            "D08 banner arsip masih tampil setelah Pulihkan produk diketuk"
        )
        let backFromRestored = waitForButton("product-detail-back", "D08 tombol Kembali tidak muncul pascapemulihan")
        scrollDownToTap(backFromRestored, "D08 tombol Kembali ke Produk belum hittable pascapemulihan")

        // Kembali ke D06 yang masih di filter Arsip -> membuktikan state kosong filter Arsip ("Belum ada produk diarsipkan").
        waitLabel(
            archivedFilterChip,
            equals: "Arsip (0)",
            "D06 hitungan chip Arsip tidak kembali menjadi 0 setelah produk dipulihkan",
            timeout: 10
        )
        XCTAssertTrue(
            app.staticTexts["Belum ada produk diarsipkan"].waitForExistence(timeout: 10),
            "D06 state kosong filter Arsip ('Belum ada produk diarsipkan') tidak muncul"
        )
        captureState("06-d06-archived-empty")
        tapButton("products-filter-active", "D06 chip filter Aktif gagal diketuk")
        XCTAssertTrue(
            app.buttons.matching(identifier: "products-filter-active").firstMatch.isSelected,
            "D06 chip filter Aktif tidak bertanda isSelected"
        )
        _ = waitFor("product-row-Mi Goreng", "D06 baris Mi Goreng tidak kembali ke filter Aktif")

        // BLOK 1B · D06 cari barcode berawalan nol deterministik tanpa risiko lulus palsu:
        // mulai dari query tak cocok (`00899886620147`) sampai empty state terkunci dan baris lama hilang,
        // lalu hapus 1 karakter buntut langsung menjadi `0089988662014` tanpa singgah query kosong atau jeda buta.
        let catalogSearch = waitFor("products-search", "D06 kolom cari produk tidak muncul")
        catalogSearch.tap()
        catalogSearch.typeText(lockedMissBarcodeQuery)
        waitValue(
            catalogSearch,
            equals: lockedMissBarcodeQuery,
            "D06 query pengunci empty state sebelum cari barcode tidak cocok"
        )
        let emptySearchTitle = app.staticTexts["Produk tidak ditemukan"]
        XCTAssertTrue(
            emptySearchTitle.waitForExistence(timeout: 10),
            "D06 empty state pengunci ('Produk tidak ditemukan') tidak muncul sebelum transisi ke barcode"
        )
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: element("product-row-Mi Goreng"))],
                timeout: 10
            ),
            .completed,
            "D06 baris pra-cari Mi Goreng belum hilang saat empty state dikunci"
        )
        XCTAssertTrue(
            app.staticTexts["Coba kata kunci lain, atau periksa ejaan nama dan barcode."].exists,
            "D06 pesan bantu pencarian kosong tidak muncul saat penguncian empty state"
        )
        XCTAssertFalse(
            element("products-add-empty").exists,
            "D06 CTA Tambah produk kosong tidak boleh tampil saat pencarian aktif"
        )

        // Ubah langsung `00899886620147` -> `0089988662014` lewat 1 backspace + submit.
        catalogSearch.typeText(XCUIKeyboardKey.delete.rawValue + "\n")
        dismissKeyboardIfPresent()
        waitValue(
            catalogSearch,
            equals: leadingZeroBarcode,
            "D06 query tidak berubah langsung menjadi barcode berawalan nol"
        )
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: emptySearchTitle)],
                timeout: 10
            ),
            .completed,
            "D06 empty state belum hilang sesudah query diubah langsung ke barcode"
        )
        let barcodeMatchedRow = waitFor(
            "product-row-Mi Goreng",
            "D06 pencarian kode barcode berawalan nol tidak menemukan Mi Goreng",
            timeout: 10
        )
        XCTAssertTrue(
            waitUntil(timeout: 10) {
                (catalogSearch.value as? String) == leadingZeroBarcode
                    && self.voiceOverLabel(of: barcodeMatchedRow).contains("stok 28 bungkus")
            },
            "D06 hasil cari barcode tidak memuat saldo 28 bungkus pada query tepat '\(leadingZeroBarcode)': value=\(String(describing: catalogSearch.value)), row=\(voiceOverLabel(of: barcodeMatchedRow))"
        )
        captureState("07-d06-barcode-match")

        tapLabelButton("Hapus pencarian", "D06 tombol Hapus pencarian tidak muncul setelah cari barcode")
        catalogSearch.tap()
        catalogSearch.typeText(unmatchedQuery + "\n")
        dismissKeyboardIfPresent()
        waitValue(catalogSearch, equals: unmatchedQuery, "D06 query tak cocok tidak terisi")
        XCTAssertTrue(
            emptySearchTitle.waitForExistence(timeout: 10),
            "D06 judul state pencarian kosong ('Produk tidak ditemukan') tidak muncul"
        )
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: element("product-row-Mi Goreng"))],
                timeout: 10
            ),
            .completed,
            "D06 baris Mi Goreng masih tampil saat query pencarian tidak cocok"
        )
        XCTAssertTrue(
            app.staticTexts["Coba kata kunci lain, atau periksa ejaan nama dan barcode."].exists,
            "D06 pesan bantu pencarian kosong tidak muncul"
        )
        XCTAssertFalse(
            element("products-add-empty").exists,
            "D06 CTA Tambah produk kosong tidak boleh tampil saat pencarian sedang aktif"
        )
        captureState("08-d06-search-empty")

        tapLabelButton("Hapus pencarian", "D06 tombol Hapus pencarian tidak muncul pada state hasil kosong")
        let restoredCatalogRow = waitFor(
            "product-row-Mi Goreng",
            "D06 baris Mi Goreng tidak kembali setelah pencarian dihapus"
        )
        restoredCatalogRow.tap()

        // BLOK 3B & BLOK 4 · D08 -> D09 tambah satuan, validasi faktor tak sah (0 & 1),
        // penolakan duplikat nama satuan & barcode, lalu Edit Satuan -> preview '1 Dus = 40 bungkus'.
        _ = waitFor("product-detail-name", "D08 detail Mi Goreng tidak terbuka untuk uji satuan")
        XCTAssertTrue(
            app.staticTexts["Dasar"].waitForExistence(timeout: 10),
            "D08 daftar satuan belum siap sebelum membuka D09"
        )
        scrollToTap(
            waitForButton("product-add-unit", "D08 tombol Satuan lain tidak muncul"),
            "D08 tombol Satuan lain belum hittable di atas tab bar"
        )
        XCTAssertTrue(
            app.staticTexts["Satuan Tambahan"].waitForExistence(timeout: 10),
            "D09 judul Satuan Tambahan tidak muncul dari D08"
        )

        let unitLabelField = waitFor("unit-label", "D09 kolom nama satuan tidak muncul")
        unitLabelField.tap()
        unitLabelField.typeText("Dus")

        let unitFactorField = waitFor("unit-factor", "D09 kolom isi per satuan tidak muncul")
        unitFactorField.tap()
        unitFactorField.typeText("0")
        tapButton("unit-done", "D09 pil Selesai tidak muncul saat isi faktor 0")

        let unitPreview = waitFor("unit-preview", "D09 pratinjau konversi satuan tidak muncul")
        waitLabel(
            unitPreview,
            equals: "1 Dus = ? bungkus",
            "D09 pratinjau faktor 0 seharusnya '1 Dus = ? bungkus'"
        )
        tapButton("unit-save", "D09 tombol Simpan satuan tidak muncul pada uji faktor 0")
        XCTAssertTrue(
            app.staticTexts["Faktor satuan harus lebih dari nol."].waitForExistence(timeout: 5),
            "D09 pesan penolakan faktor <= 0 tidak muncul"
        )
        captureState("09-d09-invalid-factor-zero")

        replaceText(in: unitFactorField, with: "1")
        tapButton("unit-done", "D09 pil Selesai tidak muncul saat isi faktor 1")
        waitLabel(
            unitPreview,
            equals: "1 Dus = 1 bungkus",
            "D09 pratinjau faktor 1 seharusnya '1 Dus = 1 bungkus'"
        )
        tapButton("unit-save", "D09 tombol Simpan satuan tidak muncul pada uji faktor 1")
        XCTAssertTrue(
            app.staticTexts["Faktor 1 sama dengan satuan dasar. Isi jumlah satuan dasar per satu satuan ini."]
                .waitForExistence(timeout: 5),
            "D09 pesan penolakan faktor == 1 (sama dengan satuan dasar) tidak muncul"
        )
        captureState("10-d09-invalid-factor-one")

        // Simpan awal Dus = 36 bungkus (Rp132.000) agar jalur Edit Satuan mengubah 36 -> 40 secara nyata.
        replaceText(in: unitFactorField, with: "36")
        // Tutup keyboard dulu: kolom harga ada di bawah kolom faktor dan
        // tertutup keyboard kalau tetap fokus.
        tapButton("unit-done", "D09 pil Selesai tidak muncul setelah isi faktor 36")
        let unitPriceField = waitFor("unit-price", "D09 kolom harga satuan tidak muncul")
        revealAndTap(unitPriceField, "D09 kolom harga satuan tidak bisa diketuk")
        unitPriceField.typeText("132000")
        tapButton("unit-done", "D09 pil Selesai tidak muncul saat isi faktor 36 dan harga")
        waitLabel(
            unitPreview,
            equals: "1 Dus = 36 bungkus",
            "D09 pratinjau konversi 36 tidak cocok"
        )
        tapButton("unit-save", "D09 tombol Simpan satuan tidak muncul saat menyimpan Dus = 36")

        XCTAssertTrue(
            app.staticTexts["1 Dus = 36 bungkus"].waitForExistence(timeout: 10),
            "D08 badge konversi '1 Dus = 36 bungkus' tidak muncul setelah simpan satuan"
        )

        // Uji penolakan duplikat label satuan ('Dus') dan duplikat barcode ('0089988662014') di D09.
        scrollToTap(
            waitForButton("product-add-unit", "D08 tombol Satuan lain tidak muncul untuk uji duplikat"),
            "D08 tombol Satuan lain belum hittable untuk uji duplikat"
        )
        let dupLabelField = waitFor("unit-label", "D09 kolom nama satuan tidak muncul pada uji duplikat")
        dupLabelField.tap()
        dupLabelField.typeText("Dus")
        let dupFactorField = waitFor("unit-factor", "D09 kolom faktor tidak muncul pada uji duplikat")
        dupFactorField.tap()
        dupFactorField.typeText("40")
        tapButton("unit-done", "D09 pil Selesai tidak muncul pada uji duplikat Dus")
        let dupPreview = waitFor("unit-preview", "D09 pratinjau konversi tidak muncul pada uji duplikat")
        waitLabel(
            dupPreview,
            equals: "1 Dus = 40 bungkus",
            "D09 pratinjau '1 Dus = 40 bungkus' tidak cocok pada uji duplikat"
        )
        tapButton("unit-save", "D09 tombol Simpan satuan tidak muncul pada uji duplikat nama")
        XCTAssertTrue(
            app.staticTexts["Satuan Dus sudah ada di produk ini."].waitForExistence(timeout: 10),
            "D09 pesan penolakan nama satuan duplikat ('Satuan Dus sudah ada di produk ini.') tidak muncul"
        )
        captureState("11-d09-invalid-duplicate-label")

        replaceText(in: dupLabelField, with: "Pak")
        tapButton("unit-done", "D09 pil Selesai tidak muncul setelah ubah nama ke Pak")
        waitLabel(
            dupPreview,
            equals: "1 Pak = 40 bungkus",
            "D09 pratinjau '1 Pak = 40 bungkus' tidak cocok sesudah ganti nama satuan"
        )
        let dupBarcodeField = waitFor("unit-barcode", "D09 kolom barcode satuan tidak muncul")
        revealAndTap(dupBarcodeField, "D09 kolom barcode satuan tidak bisa diketuk")
        dupBarcodeField.typeText(leadingZeroBarcode)
        waitValue(
            dupBarcodeField,
            equals: leadingZeroBarcode,
            "D09 nilai barcode satuan duplikat tidak cocok"
        )
        tapButton("unit-done", "D09 pil Selesai tidak muncul setelah isi barcode satuan duplikat")
        tapButton("unit-save", "D09 tombol Simpan satuan tidak muncul pada uji duplikat barcode")
        let dupBarcodeBanner = app.staticTexts["Barcode \(leadingZeroBarcode) sudah dipakai produk aktif lain."]
        XCTAssertTrue(
            dupBarcodeBanner.waitForExistence(timeout: 10),
            "D09 pesan penolakan barcode satuan duplikat tidak muncul"
        )
        if !dupBarcodeBanner.isHittable {
            swipeDownToward(dupLabelField)
        }
        captureState("12-d09-invalid-duplicate-barcode")
        tapLabelButton("Kembali ke Detail Produk", "D09 tombol kembali ke D08 tidak muncul")

        // Buka D09 mode Edit Satuan dari menu 'Aksi satuan' pada baris Dus di D08, ubah faktor 36 -> 40.
        _ = waitFor("product-detail-name", "D08 tidak kembali setelah menutup form duplikat D09")
        let unitActionMenu = app.buttons["Aksi satuan"]
        XCTAssertTrue(unitActionMenu.waitForExistence(timeout: 10), "D08 menu Aksi satuan pada baris Dus tidak muncul")
        scrollToTap(unitActionMenu, "D08 tombol menu Aksi satuan belum hittable di atas tab bar")
        tapMenuOrButtonLabel("Edit satuan", "D08 aksi menu Edit satuan tidak muncul")

        XCTAssertTrue(
            app.staticTexts["Edit Satuan"].waitForExistence(timeout: 10),
            "D09 judul mode Edit Satuan tidak muncul"
        )
        let editUnitLabel = waitFor("unit-label", "D09 Edit kolom nama satuan tidak muncul")
        waitValue(editUnitLabel, equals: "Dus", "D09 Edit prefill nama satuan bukan Dus")
        let editUnitFactor = waitFor("unit-factor", "D09 Edit kolom faktor tidak muncul")
        waitValue(editUnitFactor, equals: "36", "D09 Edit prefill faktor satuan bukan 36")
        let editUnitPrice = waitFor("unit-price", "D09 Edit kolom harga tidak muncul")
        waitValue(editUnitPrice, equals: "132.000", "D09 Edit prefill harga satuan bukan 132.000")

        replaceText(in: editUnitFactor, with: "40")
        tapButton("unit-done", "D09 Edit pil Selesai tidak muncul setelah ubah faktor ke 40")
        let editedPreview = waitFor("unit-preview", "D09 Edit pratinjau konversi tidak muncul")
        waitLabel(
            editedPreview,
            equals: "1 Dus = 40 bungkus",
            "D09 Edit pratinjau bukan '1 Dus = 40 bungkus'"
        )
        captureState("13-d09-edit-unit-valid")
        tapButton("unit-save", "D09 Edit tombol Simpan satuan tidak muncul")

        // BLOK 5 · D10 validasi jumlah kosong + simpan 1 Dus (40 bungkus) dari saldo 28 ke 68 bungkus & verifikasi riwayat +40.
        let receiveStockButton = waitForButton("product-receive-stock", "D08 tombol Tambah stok tidak muncul setelah Edit Satuan")
        scrollDownToTap(receiveStockButton, "D08 tombol Tambah stok belum hittable setelah scroll kembali ke atas")

        let dusUnitPill = waitForButton("stock-receipt-unit-Dus", "D10 pil satuan masuk Dus tidak muncul")
        waitLabel(
            dusUnitPill,
            equals: "Dus (40 bungkus)",
            "D10 label pil satuan alternatif bukan 'Dus (40 bungkus)'"
        )
        tapButton("stock-receipt-unit-Dus", "D10 pil satuan masuk Dus gagal diketuk")
        XCTAssertTrue(
            app.buttons.matching(identifier: "stock-receipt-unit-Dus").firstMatch.isSelected,
            "D10 pil satuan Dus tidak bertanda isSelected setelah dipilih"
        )
        XCTAssertTrue(
            app.staticTexts["Jumlah bulat Dus"].exists,
            "D10 petunjuk jumlah bulat satuan alternatif tidak tampil saat Dus dipilih"
        )

        // State invalid D10: simpan sebelum jumlah diisi harus ditolak dengan pesan wajib diisi.
        tapButton("stock-receipt-save", "D10 tombol Simpan stok masuk tidak muncul saat uji jumlah kosong")
        let emptyQuantityBanner = app.staticTexts["Jumlah wajib diisi."]
        XCTAssertTrue(
            emptyQuantityBanner.waitForExistence(timeout: 5),
            "D10 pesan penolakan jumlah masuk kosong ('Jumlah wajib diisi.') tidak muncul"
        )
        captureState("14-d10-invalid-empty-quantity")

        // Begitu kolom tidak kosong, pesan 'wajib diisi' yang usang harus hilang,
        // dan validasi jumlah tidak sah ('0' Dus) yang tepat harus tampil.
        let caseQtyField = waitFor("stock-receipt-quantity", "D10 kolom jumlah masuk tidak muncul untuk 1 Dus")
        caseQtyField.tap()
        caseQtyField.typeText("0")
        waitValue(caseQtyField, equals: "0", "D10 kolom jumlah sementara '0' tidak terisi")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: emptyQuantityBanner)],
                timeout: 5
            ),
            .completed,
            "D10 banner 'Jumlah wajib diisi.' masih tampil setelah kolom jumlah berisi '0'"
        )
        XCTAssertTrue(
            app.staticTexts["Jumlah tidak bisa dikonversi ke bungkus."].exists,
            "D10 validasi jumlah tidak sah untuk '0' Dus tidak tampil di kartu konversi"
        )

        // Simpan '0' tetap ditolak dengan pesan minimum satuan yang tersedia.
        tapButton("stock-receipt-done", "D10 tombol Selesai tidak muncul saat isi 0 Dus")
        tapButton("stock-receipt-save", "D10 tombol Simpan stok masuk tidak muncul saat uji jumlah 0")
        let invalidQuantityBanner = app.staticTexts["Kuantitas minimal 1 Dus."]
        XCTAssertTrue(
            invalidQuantityBanner.waitForExistence(timeout: 5),
            "D10 penolakan simpan 0 Dus tidak memakai pesan minimum 'Kuantitas minimal 1 Dus.'"
        )

        // Begitu jumlah menjadi valid ('1' Dus -> 28 + 40 = 68 bungkus), banner jumlah harus hilang sebelum state 15.
        caseQtyField.tap()
        caseQtyField.typeText(XCUIKeyboardKey.delete.rawValue + "1")
        waitValue(caseQtyField, equals: "1", "D10 kolom jumlah 1 Dus tidak terisi '1'")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: absentPredicate, object: invalidQuantityBanner)],
                timeout: 5
            ),
            .completed,
            "D10 banner jumlah tidak sah belum hilang setelah input menjadi valid ('1' Dus)"
        )
        tapButton("stock-receipt-done", "D10 pil Selesai tidak muncul setelah ketik 1 Dus")

        let casePreview = waitFor("stock-receipt-preview", "D10 pratinjau konversi 1 Dus tidak muncul")
        waitLabel(
            casePreview,
            equals: "28 + 40 = 68 bungkus",
            "D10 pratinjau konversi 1 Dus dari saldo 28 bukan '28 + 40 = 68 bungkus'"
        )
        XCTAssertFalse(
            emptyQuantityBanner.exists,
            "D10 banner lama 'Jumlah wajib diisi.' masih tampil sebelum capture state 15"
        )
        XCTAssertFalse(
            invalidQuantityBanner.exists,
            "D10 banner jumlah tidak sah masih tampil padahal jumlah sudah valid sebelum capture state 15"
        )
        captureState("15-d10-case-receipt-preview")
        tapButton("stock-receipt-save", "D10 tombol Simpan stok masuk 1 Dus tidak muncul")

        _ = waitFor("product-detail-name", "D08 tidak kembali setelah simpan 1 Dus")
        let finalDetailBalance = waitFor("product-detail-balance", "D08 saldo akhir tidak muncul setelah simpan 1 Dus")
        waitLabel(
            finalDetailBalance,
            equals: "68 bungkus",
            "D08 saldo akhir Mi Goreng setelah terima 1 Dus bukan 68 bungkus",
            timeout: 10
        )
        XCTAssertTrue(
            app.staticTexts["1 Dus = 40 bungkus"].exists,
            "D08 badge konversi '1 Dus = 40 bungkus' hilang setelah penerimaan stok"
        )
        let caseMovementRow = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
                "Stok masuk",
                "+40",
                "Saldo 68 bungkus"
            )
        ).firstMatch
        XCTAssertTrue(
            caseMovementRow.waitForExistence(timeout: 10),
            "D08 riwayat mutasi stok masuk 1 Dus (+40, Saldo 68 bungkus) tidak muncul"
        )
        captureState("16-d08-after-case-receipt")

        let finalBackButton = waitForButton(
            "product-detail-back",
            "D08 tombol Kembali ke Produk tidak muncul setelah terima 1 Dus"
        )
        scrollDownToTap(
            finalBackButton,
            "D08 tombol Kembali ke Produk belum kembali ke viewport setelah terima 1 Dus"
        )
        let updatedMiGorengRow = waitFor("product-row-Mi Goreng", "D06 baris Mi Goreng tidak muncul setelah kembali dari D08")
        XCTAssertTrue(
            waitUntil(timeout: 10) {
                let label = self.voiceOverLabel(of: updatedMiGorengRow)
                return label.contains("stok 68 bungkus") && label.contains("1 Dus = 40")
            },
            "D06 baris Mi Goreng tidak memperbarui saldo 68 bungkus + ringkasan satuan '1 Dus = 40': \(voiceOverLabel(of: updatedMiGorengRow))"
        )
    }

    // MARK: - Helpers

    private func waitUntil(
        timeout: TimeInterval = 5,
        pollInterval: TimeInterval = 0.1,
        condition: () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(pollInterval))
        }
        return condition()
    }

    private func voiceOverLabel(of root: XCUIElement) -> String {
        if !root.label.isEmpty {
            return root.label
        }
        let child = root.descendants(matching: .any).matching(NSPredicate(format: "label != ''")).firstMatch
        return child.exists ? child.label : ""
    }
    /// Any element with this identifier, whichever accessibility type it lands
    /// on (button, cell, static text).
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    private func waitFor(
        _ identifier: String,
        _ message: String,
        timeout: TimeInterval = 30
    ) -> XCUIElement {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), message)
        return found
    }

    private func tap(_ identifier: String, _ message: String) {
        let target = waitFor(identifier, message)
        if !target.isHittable {
            app.swipeUp()
        }
        target.tap()
    }

    /// The software keyboard covers the lower half on an iPhone and hides
    /// buttons below it. The Batch 2 product/stock forms keep `Selesai` in
    /// the pinned header while a field is focused (the iOS 26 `.keyboard`
    /// toolbar floats over the fields); the other screens still carry the
    /// keyboard toolbar, so it stays the fallback.
    private func dismissKeyboard() {
        for candidate in [
            app.buttons["product-form-done"],
            app.buttons["stock-receipt-done"],
            app.buttons["stock-count-done"],
            app.buttons["unit-done"],
            app.toolbars.buttons["Selesai"],
        ] {
            if candidate.exists, candidate.isHittable {
                candidate.tap()
                return
            }
        }
    }

    /// Waits for a `Button` strictly by its accessibility identifier.
    @discardableResult
    private func waitForButton(
        _ identifier: String,
        _ message: String,
        timeout: TimeInterval = 30
    ) -> XCUIElement {
        let target = app.buttons.matching(identifier: identifier).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: timeout), message)
        return target
    }

    /// Taps a fixed-chrome `Button` (such as a floating capsule tab button,
    /// bottom `safeAreaInset` CTA, or unique toolbar button) strictly by
    /// accessibility identifier, waiting for transition animations to settle
    /// without swiping the underlying scroll view.
    private func tapButton(
        _ identifier: String,
        _ message: String,
        timeout: TimeInterval = 30
    ) {
        let target = waitForButton(identifier, message, timeout: timeout)
        let hittable = NSPredicate(format: "isHittable == true")
        let expectation = XCTNSPredicateExpectation(predicate: hittable, object: target)
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: 10),
            .completed,
            "\(message) (belum hittable: \(target.frame))"
        )
        target.tap()
    }

    /// Taps a toolbar button strictly by its unique accessibility identifier (never by
    /// shared `"Tutup"` label), waiting for sheet dismissal transitions to finish.
    private func tapUniqueToolbar(
        _ identifier: String,
        _ message: String,
        timeout: TimeInterval = 30
    ) {
        tapButton(identifier, message, timeout: timeout)
    }

    /// Exits `.searchable` presentation on D14 without closing the cart sheet.
    ///
    /// While `.searchable` is focused on iOS 26 (`id_ID`), submitting `\n` keeps
    /// search presentation active and hides the `Keranjang` navigation bar, while
    /// UIKit's trailing circular `[X]` search-dismiss button in `navigationBars`
    /// carries the label `"Tutup"`. Tapping that button exits search, lowers the
    /// keyboard, and restores `cart-close`, `cart-discount-open`, and `cart-pay`
    /// directly on the open cart sheet—avoiding an occluded background tap on
    /// `sales-quick-sale` at `(364, 84)`, which hit `Kosongkan keranjang` and
    /// opened the confirmation popover in run 47633106483.
    private func dismissCartSearch(_ search: XCUIElement) {
        search.tap()
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        search.typeText("\n")

        let hittable = NSPredicate(format: "isHittable == true")
        let discountButton = app.buttons.matching(identifier: "cart-discount-open").firstMatch
        if !(discountButton.exists && discountButton.isHittable) {
            let searchClose = app.navigationBars.buttons.matching(
                NSPredicate(format: "label IN %@", ["Tutup", "Batal", "Cancel"])
            ).firstMatch
            XCTAssertTrue(
                searchClose.waitForExistence(timeout: 15),
                "D14 tombol tutup pencarian tidak muncul"
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: searchClose)], timeout: 5),
                .completed,
                "D14 tombol tutup pencarian belum hittable"
            )
            searchClose.tap()
        }

        let restoredClose = waitForButton(
            "cart-close",
            "D14 tombol Tutup keranjang tidak kembali setelah pencarian ditutup",
            timeout: 15
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: restoredClose)], timeout: 10),
            .completed,
            "D14 tombol Tutup keranjang belum hittable setelah pencarian ditutup"
        )
        let restoredDiscount = waitForButton(
            "cart-discount-open",
            "D14 tombol Diskon tidak kembali setelah pencarian ditutup",
            timeout: 15
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: restoredDiscount)], timeout: 10),
            .completed,
            "D14 tombol Diskon belum hittable setelah pencarian ditutup"
        )
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            let keyboardHidden = NSPredicate(format: "exists == false OR isHittable == false")
            XCTAssertEqual(
                XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: keyboardHidden, object: keyboard)], timeout: 10),
                .completed,
                "D14 keyboard belum turun setelah pencarian ditutup"
            )
        }
    }

    private func dismissKeyboardIfPresent() {
        dismissKeyboard()
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            let keyboardHidden = NSPredicate(format: "exists == false OR isHittable == false")
            _ = XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: keyboardHidden, object: keyboard)],
                timeout: 5
            )
        }
    }

    private func replaceText(in field: XCUIElement, with text: String, deleteCount: Int = 8) {
        revealAndTap(field, "Kolom teks tidak bisa diketuk untuk diganti")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: deleteCount))
        field.typeText(text)
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: field)],
                timeout: 5
            ),
            .completed,
            "Nilai kolom teks tidak terisi '\(text)': \(String(describing: field.value))"
        )
    }

    private func tapLabelButton(_ label: String, _ message: String, timeout: TimeInterval = 10) {
        let target = app.buttons[label]
        XCTAssertTrue(target.waitForExistence(timeout: timeout), message)
        let hittable = NSPredicate(format: "isHittable == true")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: target)], timeout: 10),
            .completed,
            "\(message) (belum hittable: \(target.frame))"
        )
        target.tap()
    }

    /// The scroll view of the screen or sheet that is actually in front. A
    /// `NavigationStack` keeps the previous screen in the tree, and a sheet
    /// keeps the screen below it, so `app.scrollViews.firstMatch` can belong to
    /// the wrong layer: prefer a hittable scroll view whose frame holds the
    /// target, then any hittable one, then the app itself.
    private func scrollContainer(toward target: XCUIElement) -> XCUIElement? {
        let candidates = app.scrollViews.allElementsBoundByIndex
            .filter { $0.exists && $0.isHittable }
        if let holding = candidates.first(where: { $0.frame.intersects(target.frame) }) {
            return holding
        }
        return candidates.first
    }

    /// The frontmost vertical scroll view. A sheet keeps the screen below it in
    /// the element tree, so with both layers hittable the later match is the
    /// one that owns the gesture and the earlier one would swallow the swipe.
    private func frontmostScrollContainer(toward target: XCUIElement) -> XCUIElement? {
        let vertical = app.scrollViews.allElementsBoundByIndex
            .filter { $0.exists && $0.isHittable && $0.frame.height > 120 }
        if let holding = vertical.last(where: { $0.frame.intersects(target.frame) }) {
            return holding
        }
        return vertical.last
    }

    /// Checks sensible on-screen visibility for a static or interactive element
    /// against the active scroll viewport (clipped above any sticky footer CTA),
    /// rather than relying on `.exists` (which stays true off-screen in a `VStack`).
    private func isVisibleInViewport(
        _ element: XCUIElement,
        within container: XCUIElement?,
        bottomObstruction: XCUIElement?
    ) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard frame.width > 0, frame.height > 0 else { return false }
        let viewport = container?.frame ?? app.frame
        guard viewport.width > 0, viewport.height > 0 else { return false }
        var visibleMaxY = viewport.maxY
        if let obstruction = bottomObstruction,
           obstruction.exists,
           obstruction.frame.minY > viewport.minY {
            visibleMaxY = min(visibleMaxY, obstruction.frame.minY)
        }
        return frame.minX >= viewport.minX
            && frame.maxX <= viewport.maxX
            && frame.minY >= viewport.minY
            && frame.maxY <= visibleMaxY
    }

    /// Scrolls the frontmost sheet scroll view with a bounded swipe count until
    /// both `primary` (e.g. static empty-units text) and `secondaryField` (e.g.
    /// leading-zero barcode field) sit completely inside the visible viewport at
    /// the same time.
    private func scrollSheetUntilBothVisible(
        primary: XCUIElement,
        secondaryField: XCUIElement,
        expectedFieldValue: String,
        bottomObstruction: XCUIElement,
        _ message: String,
        maxSwipes: Int = 3
    ) {
        let bothVisible: () -> Bool = {
            let container = self.frontmostScrollContainer(toward: secondaryField)
            return self.isVisibleInViewport(primary, within: container, bottomObstruction: bottomObstruction)
                && self.isVisibleInViewport(secondaryField, within: container, bottomObstruction: bottomObstruction)
                && secondaryField.isHittable
                && (secondaryField.value as? String) == expectedFieldValue
        }

        var swipes = 0
        while !bothVisible(), swipes < maxSwipes {
            if let container = frontmostScrollContainer(toward: secondaryField) {
                container.swipeUp()
            } else {
                app.swipeUp()
            }
            swipes += 1
            _ = waitUntil(timeout: 1.5) { bothVisible() }
        }

        let containerFrame = frontmostScrollContainer(toward: secondaryField)?.frame ?? app.frame
        XCTAssertTrue(
            waitUntil(timeout: 3) { bothVisible() },
            "\(message): primaryFrame=\(primary.frame), fieldFrame=\(secondaryField.frame), fieldHittable=\(secondaryField.isHittable), fieldValue=\(String(describing: secondaryField.value)), viewport=\(containerFrame), footer=\(bottomObstruction.frame)"
        )
    }

    private func swipeUpToward(_ target: XCUIElement) {
        if let container = scrollContainer(toward: target) {
            container.swipeUp()
        } else {
            app.swipeUp()
        }
    }

    private func swipeDownToward(_ target: XCUIElement) {
        if let container = scrollContainer(toward: target) {
            container.swipeDown()
        } else {
            app.swipeDown()
        }
    }

    /// Taps a field or control inside a form: waits for it to exist, then
    /// scrolls the front-most layer until it is hittable (a keyboard, a sheet
    /// edge, or the floating tab bar can otherwise swallow the tap).
    private func revealAndTap(_ target: XCUIElement, _ message: String, maxSwipes: Int = 4) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), message)
        let hittable = NSPredicate(format: "isHittable == true")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: target)], timeout: 2) != .completed {
            for _ in 0..<maxSwipes {
                swipeUpToward(target)
                if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: target)], timeout: 1) == .completed {
                    break
                }
            }
        }
        XCTAssertTrue(target.isHittable, "\(message): frame=\(target.frame)")
        target.tap()
    }

    private func isClearOfFloatingTabBar(_ target: XCUIElement) -> Bool {
        guard target.exists, target.isHittable else { return false }
        let tabScan = app.buttons.matching(identifier: "tab-scan").firstMatch
        if tabScan.exists, tabScan.isHittable, tabScan.frame.minY > 0 {
            let midY = target.frame.minY + (target.frame.height / 2.0)
            return midY < tabScan.frame.minY
        }
        return true
    }

    private func scrollToTap(_ target: XCUIElement, _ message: String, maxSwipes: Int = 4) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), message)
        var attempts = 0
        while !isClearOfFloatingTabBar(target), attempts < maxSwipes {
            swipeUpToward(target)
            attempts += 1
        }
        XCTAssertTrue(
            waitUntil(timeout: 5) { self.isClearOfFloatingTabBar(target) },
            "\(message): frame=\(target.frame)"
        )
        target.tap()
    }

    private func scrollDownToTap(_ target: XCUIElement, _ message: String, maxSwipes: Int = 4) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), message)
        var attempts = 0
        while !isClearOfFloatingTabBar(target), attempts < maxSwipes {
            swipeDownToward(target)
            attempts += 1
        }
        XCTAssertTrue(
            waitUntil(timeout: 5) { self.isClearOfFloatingTabBar(target) },
            "\(message): frame=\(target.frame)"
        )
        target.tap()
    }

    /// The simulator's camera permission sheet belongs to SpringBoard, not to
    /// the app, so an interruption monitor would need another app interaction
    /// to fire. The sheet is answered here by its own positive button, in the
    /// languages the runner can boot in, and only when it is actually shown.
    private func grantCameraPermissionIfAsked(timeout: TimeInterval = 10) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(
            NSPredicate(format: "label IN %@", ["Allow", "Izinkan", "OK", "Setujui"])
        ).firstMatch
        // A machine that already granted the camera shows no sheet and loses no
        // time beyond this wait.
        guard allow.waitForExistence(timeout: timeout) else { return }
        allow.tap()
    }

    private func waitLabel(
        _ element: XCUIElement,
        equals expected: String,
        _ message: String,
        timeout: TimeInterval = 5
    ) {
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: element)],
                timeout: timeout
            ),
            .completed,
            "\(message): '\(element.label)' != '\(expected)'"
        )
    }

    private func waitValue(
        _ element: XCUIElement,
        equals expected: String,
        _ message: String,
        timeout: TimeInterval = 15
    ) {
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: element)],
                timeout: timeout
            ),
            .completed,
            "\(message): '\(String(describing: element.value))' != '\(expected)'"
        )
    }

    private func tapMenuOrButtonLabel(_ label: String, _ message: String, timeout: TimeInterval = 10) {
        let button = app.buttons[label]
        let target: XCUIElement
        if button.waitForExistence(timeout: timeout) {
            target = button
        } else {
            let fallback = app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@", label)
            ).firstMatch
            XCTAssertTrue(fallback.waitForExistence(timeout: 3), message)
            target = fallback
        }
        let hittable = NSPredicate(format: "isHittable == true")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: target)], timeout: 10),
            .completed,
            "\(message) (belum hittable: \(target.frame))"
        )
        target.tap()
    }

    private static let batch2StatePrefix = "b2state-"

    /// Attaches a `keepAlways` PNG under the `b2state-` prefix so `screens-e2e-raw`
    /// keeps visual state evidence without entering the 14-step `screens-e2e` contract.
    private func captureState(_ slug: String) {
        precondition(!slug.isEmpty, "state capture slug must not be empty")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(Self.batch2StatePrefix)\(slug)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// One PNG per step. The name is the artifact file name after export.
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
