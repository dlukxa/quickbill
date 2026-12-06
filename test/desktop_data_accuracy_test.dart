import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:quickbill/models/product.dart';
import 'package:quickbill/models/product_batch.dart';
import 'package:quickbill/models/purchase_item.dart';
import 'package:quickbill/services/database_service.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_desktop_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Desktop Data Accuracy & Business Logic', () {
    test('Product.calculatedStock aggregates batches and ignores stale products.stock', () async {
      final db = await DatabaseService.instance.database;
      final now = DateTime.now().toIso8601String();

      final prodId = await db.insert('products', {
        'branch_id': 1,
        'name': 'Coca-Cola 1L',
        'base_barcode': '4790001234567',
        'price': 450.0,
        'cost_price': 350.0,
        'stock': 0.0, // Legacy column
        'track_batches': 1,
        'created_at': now,
        'updated_at': now,
      });

      await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'B1',
        barcode: '4790001234567',
        stock: 10.0,
      ));
      await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'B2',
        barcode: '4790001234567',
        stock: 20.0,
      ));

      final loaded = await DatabaseService.instance.getProductById(prodId);
      expect(loaded, isNotNull);
      expect(loaded!.stock, 0.0);
      expect(loaded.calculatedStock, 30.0);
    });

    test('PurchaseItem preserves batch fields (sellingPrice, barcode, batchNumber, expiryDate)', () {
      final exp = DateTime(2027, 6, 10);
      final item = PurchaseItem(
        productId: 1,
        productName: 'Test',
        quantity: 10.0,
        costPrice: 350.0,
        sellingPrice: 450.0,
        barcode: '4790001234567',
        batchNumber: 'B-100',
        expiryDate: exp,
      );
      final map = item.toMap();
      final decoded = PurchaseItem.fromMap(map);
      expect(decoded.sellingPrice, 450.0);
      expect(decoded.barcode, '4790001234567');
      expect(decoded.batchNumber, 'B-100');
      expect(decoded.expiryDate, exp);
    });

    test('getBatchAwareInventoryValuation computes SUM(batch.stock * batch.purchase_price) + legacy cost', () async {
      final db = await DatabaseService.instance.database;
      final now = DateTime.now().toIso8601String();

      final prodId = await db.insert('products', {
        'branch_id': 1,
        'name': 'Coca-Cola 1L',
        'base_barcode': '4790001234567',
        'price': 450.0,
        'cost_price': 340.0,
        'stock': 0.0,
        'track_batches': 1,
        'created_at': now,
        'updated_at': now,
      });
      await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'VAL-A',
        barcode: '4790001234567',
        purchasePrice: 350.0,
        sellingPrice: 450.0,
        stock: 10.0,
      ));
      await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'VAL-B',
        barcode: '4790001234567',
        purchasePrice: 360.0,
        sellingPrice: 470.0,
        stock: 20.0,
      ));

      await db.insert('products', {
        'branch_id': 1,
        'name': 'Legacy Item',
        'price': 300.0,
        'cost_price': 200.0,
        'stock': 5.0,
        'track_batches': 0,
        'created_at': now,
        'updated_at': now,
      });

      final val = await DatabaseService.instance.getBatchAwareInventoryValuation(1);
      // (10 * 350) + (20 * 360) + (5 * 200) = 3500 + 7200 + 1000 = 11700
      expect(val, 11700.0);
    });
  });
}
