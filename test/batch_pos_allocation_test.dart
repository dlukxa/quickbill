import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:quickbill/models/cart_item.dart';
import 'package:quickbill/models/product.dart';
import 'package:quickbill/models/product_batch.dart';
import 'package:quickbill/models/sale.dart';
import 'package:quickbill/models/sales_return.dart';
import 'package:quickbill/models/sales_return_item.dart';
import 'package:quickbill/services/batch_allocation_service.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:quickbill/services/gs1_barcode_parser.dart';
import 'package:quickbill/services/return_service.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_pos_alloc_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('GS1 Barcode Parser', () {
    test('parses parenthesized GS1-128 with GTIN, batch, mfg, expiry', () {
      final res = Gs1BarcodeParser.parse('(01)04790001234567(10)A001(11)261001(17)270115');
      expect(res, isNotNull);
      expect(res!.gtin, '04790001234567');
      expect(res.batchNumber, 'A001');
      expect(res.productionDate, DateTime(2026, 10, 1));
      expect(res.expiryDate, DateTime(2027, 1, 15));
    });

    test('parses raw FNC1 GS1-128 and ignores ordinary EAN-13', () {
      final gs1 = Gs1BarcodeParser.parse('01047900012345671727011510B002');
      expect(gs1, isNotNull);
      expect(gs1!.gtin, '04790001234567');
      expect(gs1.expiryDate, DateTime(2027, 1, 15));
      expect(gs1.batchNumber, 'B002');

      expect(Gs1BarcodeParser.parse('4790001234567'), isNull);
    });

    test('strips scanner symbology identifiers ]C1 and ]d2', () {
      final c1 = Gs1BarcodeParser.parse(']C101047900012345671727011510B002');
      expect(c1, isNotNull);
      expect(c1!.gtin, '04790001234567');
      expect(c1.batchNumber, 'B002');

      final d2 = Gs1BarcodeParser.parse(']d2(01)04790001234567(10)DM1');
      expect(d2, isNotNull);
      expect(d2!.batchNumber, 'DM1');
    });
  });

  group('BatchAllocationService (FEFO / FIFO)', () {
    final product = Product(id: 1, name: 'Coca-Cola 1L', price: 450.0, trackBatches: true);

    test('FEFO orders earliest expiry first, NULL expiry last, and excludes expired', () {
      final now = DateTime(2026, 12, 1);
      final batches = [
        ProductBatch(id: 1, productId: 1, batchNumber: 'EXP', barcode: '479', expiryDate: DateTime(2026, 11, 1), stock: 10, sellingPrice: 400),
        ProductBatch(id: 2, productId: 1, batchNumber: 'NULL-EXP', barcode: '479', expiryDate: null, stock: 10, sellingPrice: 450),
        ProductBatch(id: 3, productId: 1, batchNumber: 'B2', barcode: '479', expiryDate: DateTime(2027, 3, 20), stock: 20, sellingPrice: 470),
        ProductBatch(id: 4, productId: 1, batchNumber: 'B1', barcode: '479', expiryDate: DateTime(2027, 1, 15), stock: 10, sellingPrice: 450),
      ];

      final res = BatchAllocationService.allocate(
        product: product,
        batches: batches,
        requestedBaseQuantity: 25,
        policy: AllocationPolicy.fefo,
        now: now,
      );

      expect(res.isSufficient, isTrue);
      expect(res.hasMixedPrices, isTrue);
      expect(res.allocations.length, 2);
      expect(res.allocations[0].batch.batchNumber, 'B1');
      expect(res.allocations[0].quantity, 10);
      expect(res.allocations[0].unitPrice, 450);
      expect(res.allocations[1].batch.batchNumber, 'B2');
      expect(res.allocations[1].quantity, 15);
      expect(res.allocations[1].unitPrice, 470);
    });

    test('FIFO orders by createdAt ASC and reports shortfall on insufficient stock', () {
      final b1 = ProductBatch(id: 1, productId: 1, batchNumber: 'FIRST', barcode: '479', stock: 5, sellingPrice: 450, createdAt: DateTime(2026, 10, 1));
      final b2 = ProductBatch(id: 2, productId: 1, batchNumber: 'SECOND', barcode: '479', stock: 5, sellingPrice: 450, createdAt: DateTime(2026, 11, 1));

      final res = BatchAllocationService.allocate(
        product: product,
        batches: [b2, b1],
        requestedBaseQuantity: 12,
        policy: AllocationPolicy.fifo,
      );

      expect(res.isSufficient, isFalse);
      expect(res.totalAllocated, 10);
      expect(res.shortfall, 2);
      expect(res.allocations.first.batch.batchNumber, 'FIRST');
    });
  });

  group('SQLite FFI Checkout, Unit Conversion, Rollback & Returns', () {
    test('FEFO split checkout preserves batch prices, deducts baseQuantity, and ReturnService restores & blocks duplicate return', () async {
      final db = await DatabaseService.instance.database;
      final now = DateTime.now().toIso8601String();

      final prodId = await db.insert('products', {
        'branch_id': 1,
        'name': 'Coca-Cola 1L',
        'base_barcode': '4790001234567',
        'price': 450.0,
        'cost_price': 350.0,
        'stock': 0.0,
        'unit': 'pcs',
        'track_batches': 1,
        'created_at': now,
        'updated_at': now,
      });

      final idA = await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'A001',
        barcode: '4790001234567',
        expiryDate: DateTime(2027, 1, 15),
        purchasePrice: 350.0,
        sellingPrice: 450.0,
        stock: 10.0,
      ));
      final idB = await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'A002',
        barcode: '4790001234567',
        expiryDate: DateTime(2027, 3, 20),
        purchasePrice: 360.0,
        sellingPrice: 470.0,
        stock: 20.0,
      ));

      final product = (await DatabaseService.instance.getProductById(prodId))!;
      final sale = Sale(
        billNumber: 'INV-BATCH-1',
        total: 11550.0,
        itemsCount: 1,
        paymentMethod: 'cash',
      );
      final cartItems = [CartItem(product: product, quantity: 25)];

      final saleId = await DatabaseService.instance.insertSale(sale, cartItems);
      expect(saleId, isPositive);

      // Verify 2 sale_items with exact batch prices, cost snapshots, COGS, and revenue
      final saleItems = await db.query('sale_items', where: 'sale_id = ?', whereArgs: [saleId], orderBy: 'id ASC');
      expect(saleItems.length, 2);
      expect(saleItems[0]['batch_id'], idA);
      expect(saleItems[0]['quantity'], 10.0);
      expect(saleItems[0]['unit_price'], 450.0);
      expect(saleItems[0]['cost_price'], 350.0);
      expect(saleItems[0]['total'], 4500.0);
      expect(saleItems[1]['batch_id'], idB);
      expect(saleItems[1]['quantity'], 15.0);
      expect(saleItems[1]['unit_price'], 470.0);
      expect(saleItems[1]['cost_price'], 360.0);
      expect(saleItems[1]['total'], 7050.0);

      final totalRevenue = (saleItems[0]['total'] as num).toDouble() + (saleItems[1]['total'] as num).toDouble();
      final totalCogs = ((saleItems[0]['cost_price'] as num).toDouble() * (saleItems[0]['quantity'] as num).toDouble()) +
          ((saleItems[1]['cost_price'] as num).toDouble() * (saleItems[1]['quantity'] as num).toDouble());
      expect(totalRevenue, 11550.0);
      expect(totalCogs, 8900.0);

      // Verify batch stocks
      final batchesAfter = await DatabaseService.instance.getProductBatches(prodId);
      expect(batchesAfter.firstWhere((b) => b.id == idA).stock, 0.0);
      expect(batchesAfter.firstWhere((b) => b.id == idB).stock, 5.0);

      // Oversell rolls back cleanly
      await expectLater(
        DatabaseService.instance.insertSale(
          Sale(billNumber: 'INV-OVERSELL', total: 4700.0, itemsCount: 1),
          [CartItem(product: product, quantity: 10)],
        ),
        throwsException,
      );
      expect((await DatabaseService.instance.getProductBatches(prodId)).firstWhere((b) => b.id == idB).stock, 5.0);

      // Return 3 units to batch A002
      await ReturnService().processReturn(
        returnData: SalesReturn(branchId: 1, saleId: saleId, returnDate: DateTime.now(), refundAmount: 1410.0, refundType: 'cash'),
        items: [SalesReturnItem(returnId: 0, productId: prodId, batchId: idB, quantity: 3.0, refundAmount: 1410.0, condition: 'restockable')],
      );
      expect((await DatabaseService.instance.getProductBatches(prodId)).firstWhere((b) => b.id == idB).stock, 8.0);

      // Duplicate / over-return beyond 15 sold from A002 is blocked
      await expectLater(
        ReturnService().processReturn(
          returnData: SalesReturn(branchId: 1, saleId: saleId, returnDate: DateTime.now(), refundAmount: 6580.0, refundType: 'cash'),
          items: [SalesReturnItem(returnId: 0, productId: prodId, batchId: idB, quantity: 14.0, refundAmount: 6580.0, condition: 'restockable')],
        ),
        throwsException,
      );
    });

    test('Selected batch deducts baseQuantity for variable weight (500g = 0.5kg)', () async {
      final db = await DatabaseService.instance.database;
      final now = DateTime.now().toIso8601String();

      final prodId = await db.insert('products', {
        'branch_id': 1,
        'name': 'Sugar',
        'price': 300.0,
        'stock': 0.0,
        'unit': 'kg',
        'track_batches': 1,
        'created_at': now,
        'updated_at': now,
      });
      final batchId = await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'SUG-1',
        barcode: '999888',
        sellingPrice: 320.0,
        stock: 10.0,
      ));

      final product = (await DatabaseService.instance.getProductById(prodId))!;
      final saleId = await DatabaseService.instance.insertSale(
        Sale(billNumber: 'INV-KG-1', total: 160.0, itemsCount: 1),
        [
          CartItem(
            product: product,
            quantity: 500.0,
            selectedUnit: 'g',
            sellingMode: 'weight',
            customSellingPrice: 320.0,
            batchId: batchId,
            batchNumber: 'SUG-1',
            batchStock: 10.0,
          ),
        ],
      );
      expect(saleId, isPositive);

      final updatedBatch = (await DatabaseService.instance.getProductBatches(prodId)).first;
      expect(updatedBatch.stock, 9.5);
    });

    test('Concurrent sales competing for final units prevent overselling and roll back cleanly', () async {
      final db = await DatabaseService.instance.database;
      final now = DateTime.now().toIso8601String();

      final prodId = await db.insert('products', {
        'branch_id': 1,
        'name': 'Limited Stock Item',
        'price': 500.0,
        'stock': 0.0,
        'unit': 'pcs',
        'track_batches': 1,
        'created_at': now,
        'updated_at': now,
      });
      final batchId = await DatabaseService.instance.addProductBatch(ProductBatch(
        productId: prodId,
        batchNumber: 'LIM-1',
        barcode: '777666',
        sellingPrice: 500.0,
        stock: 5.0,
      ));

      final product = (await DatabaseService.instance.getProductById(prodId))!;

      int successes = 0;
      int failures = 0;
      await Future.wait([
        DatabaseService.instance
            .insertSale(Sale(billNumber: 'CONC-1', total: 2000.0, itemsCount: 1), [CartItem(product: product, quantity: 4)])
            .then((_) => successes++)
            .catchError((_) => failures++),
        DatabaseService.instance
            .insertSale(Sale(billNumber: 'CONC-2', total: 2000.0, itemsCount: 1), [CartItem(product: product, quantity: 4)])
            .then((_) => successes++)
            .catchError((_) => failures++),
      ]);

      expect(successes, 1);
      expect(failures, 1);
      final remaining = (await DatabaseService.instance.getProductBatches(prodId)).firstWhere((b) => b.id == batchId).stock;
      expect(remaining, 1.0);
    });
  });
}
