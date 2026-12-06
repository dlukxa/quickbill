import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/models/sales_csv_import_model.dart';
import 'package:quickbill/services/csv_sales_import_service.dart';
import 'package:quickbill/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_sales_csv_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('CsvSalesImportService groups multi-row bills, matches products, and imports historical sales without deducting stock', () async {
    final db = await DatabaseService.instance.database;

    final soapId = await db.insert('products', {
      'branch_id': 1,
      'name': 'Sunlight Soap 115g',
      'base_barcode': '4792024001012',
      'price': 140.0,
      'cost_price': 110.0,
      'stock': 50.0,
      'type': 'product',
      'track_batches': 0,
      'created_at': '2026-01-01T00:00:00.000',
      'updated_at': '2026-01-01T00:00:00.000',
    });

    const csvContent = '''
Bill Number,Date,Product Name,Barcode,Qty,Unit Price,Line Total,Discount,Payment Method,Customer Name,Customer Phone
INV-1001,2026-03-10 10:15,Sunlight Soap 115g,4792024001012,2,140.00,280.00,0,Cash,Kamal,0771234567
INV-1001,2026-03-10 10:15,Legacy Handmade Bun,,1,90.00,90.00,0,Cash,Kamal,0771234567
INV-1002,11/03/2026 14:30,Sunlight Soap 115g,,3,140.00,400.00,20,VISA Card,Nimali,0719998888
''';

    final bytes = Uint8List.fromList(utf8.encode(csvContent));
    final preview = await CsvSalesImportService.instance.parseAndValidateCsv(
      bytes: bytes,
      branchId: 1,
    );

    expect(preview.totalRows, 3);
    expect(preview.totalBills, 2);
    expect(preview.errorCount, 0);
    expect(preview.matchedProductsCount, 2);
    expect(preview.unmatchedProductsCount, 1);
    expect(preview.totalRevenue, closeTo(770.0, 0.01));
    expect(preview.billGroups[0].sale.paymentMethod, 'cash');
    expect(preview.billGroups[1].sale.paymentMethod, 'card');

    final summary = await CsvSalesImportService.instance.executeBatchImport(
      previewData: preview,
      conflictStrategy: SalesImportConflictStrategy.skipExisting,
      deductStock: false,
      branchId: 1,
    );

    expect(summary.billsImported, 2);
    expect(summary.itemsImported, 3);
    expect(summary.unmatchedItems, 1);
    expect(summary.failed, 0);

    // Stock preserved untouched in historical mode
    final prodRows = await db.query('products', where: 'id = ?', whereArgs: [soapId]);
    expect((prodRows.first['stock'] as num).toDouble(), closeTo(50.0, 0.001));

    // Duplicate bill skip check on re-import
    final rePreview = await CsvSalesImportService.instance.parseAndValidateCsv(
      bytes: bytes,
      branchId: 1,
    );
    expect(rePreview.duplicateBillCount, 2);

    final skipSummary = await CsvSalesImportService.instance.executeBatchImport(
      previewData: rePreview,
      conflictStrategy: SalesImportConflictStrategy.skipExisting,
      deductStock: false,
      branchId: 1,
    );
    expect(skipSummary.billsImported, 0);
    expect(skipSummary.billsSkipped, 2);

    // Sync queue populated for both bills
    final syncQueueRows = await db.query(
      'sync_queue',
      where: 'table_name = ?',
      whereArgs: ['sales'],
    );
    expect(syncQueueRows.length, 2);
  });

  test('CsvSalesImportService deducts stock when deductStock is enabled and renames duplicate bills when chosen', () async {
    final db = await DatabaseService.instance.database;

    final riceId = await db.insert('products', {
      'branch_id': 1,
      'name': 'Samba Rice 1kg',
      'price': 250.0,
      'cost_price': 210.0,
      'stock': 20.0,
      'type': 'product',
      'track_batches': 0,
      'created_at': '2026-01-01T00:00:00.000',
      'updated_at': '2026-01-01T00:00:00.000',
    });

    const csvContent = '''
Bill Number,Date,Product Name,Qty,Unit Price
INV-DUP-1,2026-03-12,Samba Rice 1kg,5,250.00
''';
    final bytes = Uint8List.fromList(utf8.encode(csvContent));
    final preview = await CsvSalesImportService.instance.parseAndValidateCsv(
      bytes: bytes,
      branchId: 1,
    );

    final firstSummary = await CsvSalesImportService.instance.executeBatchImport(
      previewData: preview,
      conflictStrategy: SalesImportConflictStrategy.skipExisting,
      deductStock: true,
      branchId: 1,
    );
    expect(firstSummary.billsImported, 1);

    final afterFirstProd = await db.query('products', where: 'id = ?', whereArgs: [riceId]);
    expect((afterFirstProd.first['stock'] as num).toDouble(), closeTo(15.0, 0.001));

    // Re-import same bill with renameDuplicate
    final dupPreview = await CsvSalesImportService.instance.parseAndValidateCsv(
      bytes: bytes,
      branchId: 1,
    );
    final dupSummary = await CsvSalesImportService.instance.executeBatchImport(
      previewData: dupPreview,
      conflictStrategy: SalesImportConflictStrategy.renameDuplicate,
      deductStock: false,
      branchId: 1,
    );
    expect(dupSummary.billsImported, 1);

    final salesRows = await db.query('sales', orderBy: 'id ASC');
    expect(salesRows.map((r) => r['bill_number']).toList(), ['INV-DUP-1', 'INV-DUP-1-DUP2']);
  });
}
