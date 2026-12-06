import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_pulse_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('getShopDashboardPulse computes drawer cash, receivables, payables, stock alerts, and 7-day bars', () async {
    final db = await DatabaseService.instance.database;
    final now = DateTime.now();
    final nowIso = now.toIso8601String();

    await db.insert('customers', {
      'branch_id': 1,
      'name': 'Sunil',
      'total_debt': 1500.0,
      'created_at': nowIso,
      'updated_at': nowIso,
    });

    await db.insert('suppliers', {
      'branch_id': 1,
      'name': 'Ceylon Foods',
      'total_pending': 4000.0,
      'created_at': nowIso,
      'updated_at': nowIso,
    });

    final pLow = await db.insert('products', {
      'branch_id': 1,
      'name': 'Tea Pack',
      'price': 300.0,
      'stock': 3.0,
      'min_stock': 10.0,
      'type': 'product',
      'created_at': nowIso,
      'updated_at': nowIso,
    });

    await db.insert('products', {
      'branch_id': 1,
      'name': 'Empty Soda',
      'price': 150.0,
      'stock': 0.0,
      'min_stock': 5.0,
      'type': 'product',
      'created_at': nowIso,
      'updated_at': nowIso,
    });

    final saleId = await db.insert('sales', {
      'branch_id': 1,
      'bill_number': 'INV-P1',
      'total': 1000.0,
      'items_count': 1,
      'payment_method': 'cash',
      'created_at': nowIso,
    });

    await db.insert('sale_items', {
      'sale_id': saleId,
      'product_id': pLow,
      'product_name': 'Tea Pack',
      'quantity': 2.0,
      'unit_price': 500.0,
      'total': 1000.0,
    });

    await db.insert('expenses', {
      'branch_id': 1,
      'category': 'Transport',
      'amount': 200.0,
      'date': nowIso,
      'created_at': nowIso,
      'updated_at': nowIso,
    });

    final pulse = await DatabaseService.instance.getShopDashboardPulse(1);
    expect(pulse['today_cash_sales'], 1000.0);
    expect(pulse['today_expenses'], 200.0);
    expect(pulse['estimated_drawer_cash'], 800.0);
    expect(pulse['customer_credit_due'], 1500.0);
    expect(pulse['customer_credit_count'], 1);
    expect(pulse['supplier_pending_due'], 4000.0);
    expect(pulse['low_stock_count'], 1);
    expect(pulse['out_of_stock_count'], 1);
    final last7 = (pulse['last_7_days'] as List).cast<Map<String, dynamic>>();
    expect(last7.length, 7);
    expect(last7.last['revenue'], 1000.0);

    final top = await DatabaseService.instance.getTopSellingProducts(
      5,
      DateTime(now.year, now.month, now.day),
      DateTime(now.year, now.month, now.day, 23, 59, 59),
      1,
    );
    expect(top.first['current_stock'], 3.0);
    expect(top.first['min_stock'], 10.0);
  });
}
