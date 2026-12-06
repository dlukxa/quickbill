import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:quickbill/models/product_batch.dart';
import 'package:quickbill/models/purchase.dart';
import 'package:quickbill/models/purchase_item.dart';
import 'package:quickbill/services/database_service.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_purchase_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Purchase, Goods Receiving & Batch Lifecycle', () {
    test('Receives new batch for existing product with shared barcode, distinct prices/dates, and prevents duplicate GRN', () async {
      final db = await DatabaseService.instance.database;
      final now = DateTime.now().toIso8601String();

      final supId = await db.insert('suppliers', {
        'branch_id': 1,
        'name': 'Coca-Cola Distributors',
        'created_at': now,
        'updated_at': now,
      });

      final prodId = await db.insert('products', {
        'branch_id': 1,
        'name': 'Coca-Cola 1L',
        'base_barcode': '4790001234567',
        'price': 450.0,
        'cost_price': 350.0,
        'stock': 0.0,
        'track_batches': 1,
        'created_at': now,
        'updated_at': now,
      });

      await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'BATCH-A',
        barcode: '4790001234567',
        purchasePrice: 350.0,
        sellingPrice: 450.0,
        expiryDate: DateTime(2027, 1, 15),
        stock: 10.0,
      ));

      final po = Purchase(
        branchId: 1,
        supplierId: supId,
        totalAmount: 7200.0,
        date: DateTime.now(),
        status: 'Received',
        items: [
          PurchaseItem(
            productId: prodId,
            productName: 'Coca-Cola 1L',
            quantity: 20.0,
            costPrice: 360.0,
            sellingPrice: 470.0,
            barcode: '4790001234567',
            batchNumber: 'BATCH-B',
            productionDate: DateTime(2026, 11, 1),
            expiryDate: DateTime(2027, 3, 20),
          ),
        ],
      );

      final poId = await DatabaseService.instance.insertPurchase(po);
      expect(poId, isPositive);

      // Idempotency: calling receivePurchase on an already Received GRN must NOT double-increment
      await DatabaseService.instance.receivePurchase(poId);

      final batches = await DatabaseService.instance.getProductBatches(prodId);
      expect(batches.length, 2);
      final batchB = batches.firstWhere((b) => b.batchNumber == 'BATCH-B');
      expect(batchB.stock, 20.0);
      expect(batchB.purchasePrice, 360.0);
      expect(batchB.sellingPrice, 470.0);
      expect(batchB.supplierName, 'Coca-Cola Distributors');
      expect(batchB.barcode, '4790001234567');

      final prod = await DatabaseService.instance.getProductById(prodId);
      expect(prod!.calculatedStock, 30.0);

      // Verify batch_stock_history recorded once
      final history = await db.query('batch_stock_history', where: 'batch_id = ? AND type = ?', whereArgs: [batchB.id, 'purchase']);
      expect(history.length, 1);
      expect(history.first['quantity_change'], 20.0);
    });

    test('Partial goods receiving updates stock incrementally and transitions Pending -> Partial -> Received', () async {
      final db = await DatabaseService.instance.database;
      final now = DateTime.now().toIso8601String();

      final supId = await db.insert('suppliers', {
        'branch_id': 1,
        'name': 'Dairy Co',
        'created_at': now,
        'updated_at': now,
      });

      final prodId = await db.insert('products', {
        'branch_id': 1,
        'name': 'Milk 1L',
        'base_barcode': '890111222',
        'price': 300.0,
        'stock': 0.0,
        'track_batches': 1,
        'created_at': now,
        'updated_at': now,
      });

      final poId = await DatabaseService.instance.insertPurchase(Purchase(
        branchId: 1,
        supplierId: supId,
        totalAmount: 2500.0,
        date: DateTime.now(),
        status: 'Pending',
        items: [
          PurchaseItem(
            productId: prodId,
            productName: 'Milk 1L',
            quantity: 10.0,
            costPrice: 250.0,
            sellingPrice: 300.0,
            batchNumber: 'MILK-B1',
          ),
        ],
      ));

      final poItems = await db.query('purchase_items', where: 'purchase_id = ?', whereArgs: [poId]);
      final itemId = poItems.first['id'] as int;

      // Receive 4 of 10 -> Partial
      await DatabaseService.instance.receivePurchasePartial(poId, {itemId: 4.0});
      var poRow = (await db.query('purchases', where: 'id = ?', whereArgs: [poId])).first;
      expect(poRow['status'], 'Partial');
      expect((await DatabaseService.instance.getProductBatches(prodId)).first.stock, 4.0);

      // Receive remaining 6 -> Received
      await DatabaseService.instance.receivePurchase(poId);
      poRow = (await db.query('purchases', where: 'id = ?', whereArgs: [poId])).first;
      expect(poRow['status'], 'Received');
      expect((await DatabaseService.instance.getProductBatches(prodId)).first.stock, 10.0);
    });
  });
}
