import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/models/csv_import_model.dart';
import 'package:quickbill/models/product.dart';
import 'package:quickbill/models/product_batch.dart';
import 'package:quickbill/services/csv_inventory_import_service.dart';
import 'package:quickbill/services/export_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_csv_test_');
  });

  tearDownAll(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('CSV Inventory Import Service Tests', () {
    test('Fault-tolerant CSV parser handles headers, Sinhala items, currency symbols, and delimiters', () async {
      // Create a test CSV with semicolon delimiter, currency prefixes, formatted numbers, and Sinhala text
      final csvContent = '''
Barcode;Product Name;Sinhala Name;Category;Selling Price;Cost Price;Stock Qty;Unit
4792015000101;Anchor Milk Powder 400g;ඇන්කර් කිරිපිටි 400g;Dairy;Rs. 1,150.00;LKR 1,020.00;45;pcs
4791001000215;Munchee Cream Cracker 490g;මන්චි ක්‍රීම් ක්‍රැකර්;Biscuits;\$380.00;340.00;60;pcs
;White Sugar 1kg;සුදු සීනි;Staples;260.00;240.00;150;kg
4792011000543;;මයිසූර් පරිප්පු;Staples;340.00;310.00;80;kg
4792019000650;Keells Sausages 500g;සොසේජස්;Meat;invalid_price;660.00;30;pcs
''';

      final testFile = File('${tempDir.path}/test_inventory.csv');
      await testFile.writeAsString(csvContent);

      // Parse using CsvInventoryImportService
      final preview = await CsvInventoryImportService.instance.parseAndValidateCsv(
        filePath: testFile.path,
        branchId: 1,
      );

      // 1. Verify delimiter detection
      expect(preview.detectedDelimiter, equals(';'));

      // 2. Verify total rows
      expect(preview.totalRows, equals(5));

      // 3. Verify column auto-mapping detected accurately
      expect(preview.columnMapping.values, contains(CsvColumnType.barcode));
      expect(preview.columnMapping.values, contains(CsvColumnType.name));
      expect(preview.columnMapping.values, contains(CsvColumnType.nameSinhala));
      expect(preview.columnMapping.values, contains(CsvColumnType.sellingPrice));
      expect(preview.columnMapping.values, contains(CsvColumnType.costPrice));
      expect(preview.columnMapping.values, contains(CsvColumnType.stock));
      expect(preview.columnMapping.values, contains(CsvColumnType.unit));

      // 4. Verify Row 1: Anchor Milk Powder
      final row1 = preview.parsedRows[0];
      expect(row1.status, equals(CsvRowValidationStatus.valid));
      expect(row1.product.name, equals('Anchor Milk Powder 400g'));
      expect(row1.product.nameSinhala, equals('ඇන්කර් කිරිපිටි 400g'));
      expect(row1.product.price, equals(1150.00));
      expect(row1.product.costPrice, equals(1020.00));
      expect(row1.product.stock, equals(45.0));
      expect(row1.product.baseBarcode, equals('4792015000101'));
      expect(row1.product.unit, equals('pcs'));

      // 5. Verify Row 2: Munchee Cream Cracker with $ symbol stripped
      final row2 = preview.parsedRows[1];
      expect(row2.status, equals(CsvRowValidationStatus.valid));
      expect(row2.product.price, equals(380.00));

      // 6. Verify Row 3: White Sugar has warning (missing barcode)
      final row3 = preview.parsedRows[2];
      expect(row3.status, equals(CsvRowValidationStatus.warning));
      expect(row3.warningMessages.any((w) => w.contains('Missing Barcode')), isTrue);
      expect(row3.product.unit, equals('kg'));

      // 7. Verify Row 4: Empty name is marked as ERROR
      final row4 = preview.parsedRows[3];
      expect(row4.status, equals(CsvRowValidationStatus.error));
      expect(row4.errorMessages.any((e) => e.contains('Missing Product Name')), isTrue);

      // 8. Verify Row 5: Invalid price is marked as ERROR
      final row5 = preview.parsedRows[4];
      expect(row5.status, equals(CsvRowValidationStatus.error));
      expect(row5.errorMessages.any((e) => e.contains('Selling Price')), isTrue);

      // Overall validation counts
      expect(preview.validCount, equals(2));
      expect(preview.warningCount, equals(1));
      expect(preview.errorCount, equals(2));
    });

    test('ConflictStrategy labels and descriptions are descriptive', () {
      expect(ImportConflictStrategy.updateAndAddStock.title, contains('Restock'));
      expect(ImportConflictStrategy.overwrite.title, contains('Overwrite'));
      expect(ImportConflictStrategy.skipExisting.title, contains('Skip Existing'));
    });

    test('ExportService.buildFullInventoryExportRows includes batches, expiry dates, pack modes & VAT', () {
      final batchProd = Product(
        id: 1,
        name: 'Anchor Milk 400g',
        nameSinhala: 'ඇන්කර් කිරිපිටි',
        nameEnglish: 'Anchor Milk Powder',
        searchAliases: 'kiri piti, anchor',
        baseBarcode: '4792015000101',
        price: 1150.0,
        costPrice: 1000.0,
        minStock: 12.0,
        category: 'Dairy',
        unit: 'pcs',
        trackBatches: true,
        allowLoose: true,
        allowPack: true,
        packPrice: 11000.0,
        packCostPrice: 9800.0,
        packSize: 10.0,
        packUnit: 'case',
        packSizeUnit: 'pcs',
        taxStatus: 'taxable',
        customTaxRate: 18.0,
      );
      final simpleProd = Product(
        id: 2,
        name: 'White Sugar',
        baseBarcode: '4792011000222',
        price: 260.0,
        costPrice: 235.0,
        stock: 45.0,
        minStock: 10.0,
        unit: 'kg',
        expiryDate: DateTime(2027, 5, 15),
      );
      final batches = {
        1: [
          ProductBatch(
            id: 10,
            productId: 1,
            batchNumber: 'B-2026-01',
            barcode: '4792015000101-B1',
            supplierName: 'Fonterra LK',
            productionDate: DateTime(2026, 1, 10),
            expiryDate: DateTime(2026, 12, 31),
            purchasePrice: 990.0,
            sellingPrice: 1150.0,
            stock: 15.0,
            initialStock: 20.0,
          ),
          ProductBatch(
            id: 11,
            productId: 1,
            batchNumber: 'B-2026-02',
            barcode: '4792015000101-B2',
            expiryDate: DateTime(2027, 6, 30),
            purchasePrice: 1020.0,
            sellingPrice: 1180.0,
            stock: 25.0,
          ),
        ],
      };

      final rows = ExportService.buildFullInventoryExportRows([batchProd, simpleProd], batches);
      expect(rows.length, 4); // header + 2 batch rows + 1 simple row
      expect(rows[0].contains('Batch Number'), isTrue);
      expect(rows[0].contains('Expiry Date'), isTrue);
      expect(rows[0].contains('Pack Price'), isTrue);
      expect(rows[0].contains('Tax / VAT Status'), isTrue);

      // First batch row
      expect(rows[1][1], 'ඇන්කර් කිරිපිටි');
      expect(rows[1][13], 'B-2026-01');
      expect(rows[1][15], '2026-12-31');
      expect(rows[1][21], 'Fonterra LK');
      expect(rows[1][26], 11000.0);
      expect(rows[1][31], 'taxable');

      // Second batch row
      expect(rows[2][13], 'B-2026-02');
      expect(rows[2][15], '2027-06-30');

      // Simple product row preserves direct expiry date
      expect(rows[3][0], 'White Sugar');
      expect(rows[3][10], 45.0);
      expect(rows[3][15], '2027-05-15');
    });
  });
}
