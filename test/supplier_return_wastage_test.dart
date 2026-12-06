import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TempPathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final Directory dir;
  _TempPathProvider(this.dir);

  @override
  Future<String?> getApplicationDocumentsPath() async => dir.path;
  @override
  Future<String?> getApplicationSupportPath() async => dir.path;
  @override
  Future<String?> getTemporaryPath() async => dir.path;
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('quickbill_sup_ret_test_');
    PathProviderPlatform.instance = _TempPathProvider(tempDir);
  });

  tearDownAll(() async {
    await DatabaseService.instance.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Distributor return (credit note & cash refund), expired/damaged wastage, and reports', () async {
    final db = await DatabaseService.instance.database;
    final now = DateTime.now().toIso8601String();

    final supId = await db.insert('suppliers', {
      'branch_id': 1,
      'name': 'ABC Distributors',
      'total_pending': 5000.0,
      'created_at': now,
      'updated_at': now,
    });

    final prodId = await db.insert('products', {
      'branch_id': 1,
      'name': 'Milk Pack',
      'price': 200.0,
      'cost_price': 150.0,
      'stock': 20.0,
      'track_batches': 1,
      'unit': 'pcs',
      'created_at': now,
      'updated_at': now,
    });

    final batch1Id = await db.insert('product_batches', {
      'branch_id': 1,
      'product_id': prodId,
      'batch_number': 'B-EXP-1',
      'barcode': '111222',
      'purchase_price': 150.0,
      'selling_price': 200.0,
      'stock': 12.0,
      'expiry_date': '2025-01-01T00:00:00.000',
      'created_at': now,
      'updated_at': now,
    });

    final batch2Id = await db.insert('product_batches', {
      'branch_id': 1,
      'product_id': prodId,
      'batch_number': 'B-GOOD-2',
      'barcode': '111222',
      'purchase_price': 150.0,
      'selling_price': 200.0,
      'stock': 8.0,
      'expiry_date': '2027-01-01T00:00:00.000',
      'created_at': now,
      'updated_at': now,
    });

    // 1. Over-return guard
    await expectLater(
      () => DatabaseService.instance.recordSupplierReturnOrWastage(
        productId: prodId,
        batchId: batch1Id,
        branchId: 1,
        quantity: 20,
        reason: 'expired',
        isSupplierReturn: true,
        supplierId: supId,
      ),
      throwsA(isA<StateError>()),
    );

    // 2. Return 5 expired units from batch1 with credit_note settlement (5 * 150 = 750)
    await DatabaseService.instance.recordSupplierReturnOrWastage(
      productId: prodId,
      batchId: batch1Id,
      branchId: 1,
      quantity: 5,
      reason: 'expired',
      isSupplierReturn: true,
      supplierId: supId,
      settlementType: 'credit_note',
      unitCost: 150.0,
    );

    final b1After = (await db.query('product_batches', where: 'id = ?', whereArgs: [batch1Id])).first;
    expect(b1After['stock'], 7.0);
    final prodAfter1 = (await db.query('products', where: 'id = ?', whereArgs: [prodId])).first;
    expect(prodAfter1['stock'], 15.0); // 7 + 8
    final supAfter1 = (await db.query('suppliers', where: 'id = ?', whereArgs: [supId])).first;
    expect(supAfter1['total_pending'], 4250.0); // 5000 - 750

    // 3. Return 2 damaged units from batch2 with cash_refund (does NOT reduce total_pending)
    await DatabaseService.instance.recordSupplierReturnOrWastage(
      productId: prodId,
      batchId: batch2Id,
      branchId: 1,
      quantity: 2,
      reason: 'damaged',
      isSupplierReturn: true,
      supplierId: supId,
      settlementType: 'cash_refund',
      unitCost: 150.0,
    );
    final supAfter2 = (await db.query('suppliers', where: 'id = ?', whereArgs: [supId])).first;
    expect(supAfter2['total_pending'], 4250.0);

    // 4. Internal damaged write-off of 3 units from batch1 (NOT a supplier return)
    await DatabaseService.instance.recordSupplierReturnOrWastage(
      productId: prodId,
      batchId: batch1Id,
      branchId: 1,
      quantity: 3,
      reason: 'damaged',
      isSupplierReturn: false,
      unitCost: 150.0,
    );

    final start = DateTime.now().subtract(const Duration(days: 1));
    final end = DateTime.now().add(const Duration(days: 1));

    final supReturns = await DatabaseService.instance.getSupplierReturnsReport(start, end, 1);
    expect(supReturns.length, 2);
    expect(supReturns.every((r) => r['supplier_name'] == 'ABC Distributors'), isTrue);

    final wastage = await DatabaseService.instance.getDamageAndWasteReport(start, end, 1);
    expect(wastage.length, 1);
    expect(wastage.first['quantity'], 3.0);
  });
}
