import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_timeline_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('getActivityTimeline aggregates all business events in chronological order', () async {
    final db = await DatabaseService.instance.database;

    final supId = await db.insert('suppliers', {
      'branch_id': 1,
      'name': 'Lanka Distributors',
      'total_pending': 2000.0,
      'created_at': '2026-01-01T08:00:00.000',
      'updated_at': '2026-01-01T08:00:00.000',
    });

    final custId = await db.insert('customers', {
      'branch_id': 1,
      'name': 'Kamal Perera',
      'total_debt': 500.0,
      'created_at': '2026-01-01T08:05:00.000',
      'updated_at': '2026-01-01T08:05:00.000',
    });

    final prodId = await db.insert('products', {
      'branch_id': 1,
      'name': 'Biscuit Tin',
      'price': 500.0,
      'cost_price': 350.0,
      'stock': 20.0,
      'track_batches': 1,
      'unit': 'pcs',
      'created_at': '2026-01-01T08:10:00.000',
      'updated_at': '2026-01-01T08:10:00.000',
    });

    final batchId = await db.insert('product_batches', {
      'branch_id': 1,
      'product_id': prodId,
      'batch_number': 'B-TL-1',
      'barcode': 'B-TL-1-BC',
      'purchase_price': 350.0,
      'selling_price': 500.0,
      'stock': 20.0,
      'created_at': '2026-01-01T08:15:00.000',
      'updated_at': '2026-01-01T08:15:00.000',
    });

    // Insert core business events with explicit chronological timestamps
    final saleId = await db.insert('sales', {
      'branch_id': 1,
      'bill_number': 'INV-1001',
      'total': 1000.0,
      'items_count': 2,
      'payment_method': 'cash',
      'customer_name': 'Kamal Perera',
      'created_at': '2026-01-02T09:00:00.000',
    });

    await db.insert('purchases', {
      'branch_id': 1,
      'supplier_id': supId,
      'total_amount': 3500.0,
      'date': '2026-01-02T10:00:00.000',
      'status': 'Received',
      'notes': 'Morning GRN',
    });

    await db.insert('stock_history', {
      'branch_id': 1,
      'product_id': prodId,
      'quantity_change': 5.0,
      'type': 'restock',
      'notes': 'Opening count adjustment',
      'created_at': '2026-01-02T11:00:00.000',
    });

    await db.insert('sales_returns', {
      'sale_id': saleId,
      'branch_id': 1,
      'return_date': '2026-01-02T12:00:00.000',
      'refund_amount': 500.0,
      'refund_type': 'cash',
      'reason': 'Wrong item',
    });

    await db.insert('expenses', {
      'branch_id': 1,
      'category': 'Electricity',
      'amount': 1200.0,
      'note': 'Monthly bill',
      'date': '2026-01-02T13:00:00.000',
      'created_at': '2026-01-02T13:00:00.000',
      'updated_at': '2026-01-02T13:00:00.000',
    });

    await db.insert('customer_payments', {
      'customer_id': custId,
      'amount': 300.0,
      'payment_date': '2026-01-02T14:00:00.000',
      'note': 'Partial settlement',
    });

    // Also trigger supplier_return and wastage via recordSupplierReturnOrWastage
    await DatabaseService.instance.recordSupplierReturnOrWastage(
      productId: prodId,
      batchId: batchId,
      branchId: 1,
      quantity: 2,
      reason: 'expired',
      isSupplierReturn: true,
      supplierId: supId,
      settlementType: 'credit_note',
      unitCost: 350.0,
    );

    await DatabaseService.instance.recordSupplierReturnOrWastage(
      productId: prodId,
      batchId: batchId,
      branchId: 1,
      quantity: 1,
      reason: 'damaged',
      isSupplierReturn: false,
      unitCost: 350.0,
    );

    // 1. Newest-first (default DESC)
    final descEvents = await DatabaseService.instance.getActivityTimeline(
      branchId: 1,
      ascending: false,
    );
    final descTypes = descEvents.map((e) => e['event_type'] as String).toSet();
    expect(
      descTypes,
      containsAll(<String>{
        'sale',
        'purchase',
        'stock',
        'supplier_return',
        'wastage',
        'customer_return',
        'expense',
        'customer_payment',
      }),
    );

    for (var i = 1; i < descEvents.length; i++) {
      final prev = descEvents[i - 1]['event_time'] as String;
      final curr = descEvents[i]['event_time'] as String;
      expect(prev.compareTo(curr) >= 0, isTrue,
          reason: 'Expected $prev >= $curr at index $i');
    }

    // Verify expected ordering among deterministic Jan-02 events (DESC)
    final jan2Desc = descEvents
        .where((e) => (e['event_time'] as String).startsWith('2026-01-02'))
        .map((e) => e['event_type'] as String)
        .toList();
    expect(jan2Desc, <String>[
      'customer_payment',
      'expense',
      'customer_return',
      'stock',
      'purchase',
      'sale',
    ]);

    // 2. Oldest-first (ASC)
    final ascEvents = await DatabaseService.instance.getActivityTimeline(
      branchId: 1,
      ascending: true,
    );
    expect(ascEvents.length, descEvents.length);

    for (var i = 1; i < ascEvents.length; i++) {
      final prev = ascEvents[i - 1]['event_time'] as String;
      final curr = ascEvents[i]['event_time'] as String;
      expect(prev.compareTo(curr) <= 0, isTrue,
          reason: 'Expected $prev <= $curr at index $i');
    }

    final jan2Asc = ascEvents
        .where((e) => (e['event_time'] as String).startsWith('2026-01-02'))
        .map((e) => e['event_type'] as String)
        .toList();
    expect(jan2Asc, <String>[
      'sale',
      'purchase',
      'stock',
      'customer_return',
      'expense',
      'customer_payment',
    ]);

    // 3. Pagination (limit + offset) covers all items without overlap or gaps
    final page1 = await DatabaseService.instance.getActivityTimeline(
      branchId: 1,
      limit: 3,
      offset: 0,
      ascending: false,
    );
    final page2 = await DatabaseService.instance.getActivityTimeline(
      branchId: 1,
      limit: 3,
      offset: 3,
      ascending: false,
    );
    final page3 = await DatabaseService.instance.getActivityTimeline(
      branchId: 1,
      limit: 3,
      offset: 6,
      ascending: false,
    );
    expect(page1.length, 3);
    expect(page2.length, 3);
    expect(page3.length, descEvents.length - 6);
    expect(
      [...page1, ...page2, ...page3].map((e) => e['title']).toList(),
      descEvents.map((e) => e['title']).toList(),
    );

    // 4. SQL-level filter & searchQuery
    final returnsOnly = await DatabaseService.instance.getActivityTimeline(
      branchId: 1,
      filter: 'returns',
    );
    expect(
      returnsOnly.map((e) => e['event_type'] as String).toSet(),
      equals(<String>{'supplier_return', 'wastage', 'customer_return'}),
    );

    final searched = await DatabaseService.instance.getActivityTimeline(
      branchId: 1,
      searchQuery: 'Electricity',
    );
    expect(searched.length, 1);
    expect(searched.first['event_type'], 'expense');
  });
}
