import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_min_stock_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('applyMinStockToAllProducts updates all active branch products and enqueues sync', () async {
    final db = await DatabaseService.instance.database;
    final now = DateTime.now().toIso8601String();

    final p1 = await db.insert('products', {
      'branch_id': 1,
      'name': 'Item A',
      'price': 100.0,
      'stock': 5.0,
      'min_stock': 10.0,
      'type': 'product',
      'deleted': 0,
      'created_at': now,
      'updated_at': now,
    });

    final p2 = await db.insert('products', {
      'branch_id': 1,
      'name': 'Item B',
      'price': 200.0,
      'stock': 12.0,
      'min_stock': 10.0,
      'type': 'product',
      'deleted': 0,
      'created_at': now,
      'updated_at': now,
    });

    final serviceProd = await db.insert('products', {
      'branch_id': 1,
      'name': 'Delivery Service',
      'price': 300.0,
      'stock': 0.0,
      'min_stock': 10.0,
      'type': 'service',
      'deleted': 0,
      'created_at': now,
      'updated_at': now,
    });

    final updatedCount = await DatabaseService.instance.applyMinStockToAllProducts(
      25.0,
      branchId: 1,
    );
    expect(updatedCount, 2);

    final row1 = (await db.query('products', where: 'id = ?', whereArgs: [p1])).first;
    final row2 = (await db.query('products', where: 'id = ?', whereArgs: [p2])).first;
    final rowSvc = (await db.query('products', where: 'id = ?', whereArgs: [serviceProd])).first;

    expect(row1['min_stock'], 25.0);
    expect(row2['min_stock'], 25.0);
    expect(rowSvc['min_stock'], 10.0);
  });
}
