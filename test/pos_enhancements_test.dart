import 'dart:io';
import 'package:csv/csv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/models/cart_item.dart';
import 'package:quickbill/models/csv_import_model.dart';
import 'package:quickbill/models/customer.dart';
import 'package:quickbill/models/product.dart';
import 'package:quickbill/models/product_batch.dart';
import 'package:quickbill/providers/held_bills_provider.dart';
import 'package:quickbill/services/csv_inventory_import_service.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:quickbill/services/export_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Held / Parked Bills Provider Tests', () {
    test('holdBill parks items & customer and takeBill restores them cleanly', () {
      final notifier = HeldBillsNotifier();
      final p = Product(id: 1, name: 'Milk Tea', price: 150.0);
      final now = DateTime.now();
      final cust = Customer(
        id: 7,
        name: 'Kamal',
        phone: '0771234567',
        createdAt: now,
        updatedAt: now,
      );

      final parked = notifier.holdBill(
        items: [CartItem(product: p, quantity: 2)],
        customer: cust,
      );

      expect(notifier.state.length, 1);
      expect(parked.label, 'Kamal');
      expect(parked.total, closeTo(300.0, 0.01));

      final resumed = notifier.takeBill(parked.id);
      expect(resumed, isNotNull);
      expect(resumed!.items.length, 1);
      expect(resumed.customer?.name, 'Kamal');
      expect(notifier.state, isEmpty);
    });
  });

  group('Inventory CSV Full Round-Trip (Export -> Re-Import) Tests', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('quickbill_roundtrip_test_');
      await databaseFactory.setDatabasesPath(tempDir.path);
    });

    tearDown(() async {
      await DatabaseService.instance.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('Exported 34-column CSV with batches, pack mode & VAT re-imports cleanly', () async {
      final prod = Product(
        id: 1,
        name: 'Anchor Milk 400g',
        nameSinhala: 'ඇන්කර් කිරිපිටි',
        baseBarcode: '4792015000101',
        price: 1150.0,
        costPrice: 1000.0,
        minStock: 10.0,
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
      final batches = {
        1: [
          ProductBatch(
            id: 10,
            productId: 1,
            batchNumber: 'RT-BATCH-01',
            barcode: '4792015000101-B1',
            supplierName: 'Fonterra LK',
            expiryDate: DateTime(2027, 8, 15),
            purchasePrice: 990.0,
            sellingPrice: 1150.0,
            stock: 15.0,
          ),
          ProductBatch(
            id: 11,
            productId: 1,
            batchNumber: 'RT-BATCH-02',
            barcode: '4792015000101-B2',
            expiryDate: DateTime(2027, 11, 30),
            purchasePrice: 1010.0,
            sellingPrice: 1150.0,
            stock: 20.0,
          ),
        ],
      };

      final rows = ExportService.buildFullInventoryExportRows([prod], batches);
      final csvStr = const ListToCsvConverter().convert(rows);
      final csvFile = File('${tempDir.path}/roundtrip.csv');
      await csvFile.writeAsString(csvStr);

      final preview = await CsvInventoryImportService.instance.parseAndValidateCsv(
        filePath: csvFile.path,
        branchId: 1,
      );

      expect(preview.errorCount, 0);
      expect(preview.parsedRows.length, 2);
      expect(preview.parsedRows[0].batchData?['batchNumber'], 'RT-BATCH-01');
      expect(preview.parsedRows[0].product.allowPack, isTrue);
      expect(preview.parsedRows[0].product.packPrice, 11000.0);
      expect(preview.parsedRows[0].product.taxStatus, 'taxable');

      final summary = await CsvInventoryImportService.instance.executeBatchImport(
        branchId: 1,
        rows: preview.parsedRows,
        conflictStrategy: ImportConflictStrategy.overwrite,
        autoGenerateBarcodes: true,
      );
      expect(summary.failed, 0);

      final db = await DatabaseService.instance.database;
      final dbProducts = await db.query('products', where: 'deleted = 0');
      expect(dbProducts.length, 1);
      expect((dbProducts.first['stock'] as num).toDouble(), closeTo(35.0, 0.01));
      expect(dbProducts.first['track_batches'], 1);

      final dbBatches = await db.query('product_batches', where: 'deleted = 0');
      expect(dbBatches.length, 2);
    });
  });
}
