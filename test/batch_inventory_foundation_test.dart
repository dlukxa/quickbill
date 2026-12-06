import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:quickbill/models/product_batch.dart';
import 'package:quickbill/services/database_service.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('quickbill_batch_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Batch-Aware Inventory Foundation (v33)', () {
    test(
      'Fresh installation supports multi-batch same barcode, selling prices, expiry, FKs, and legacy products',
      () async {
        final db = await DatabaseService.instance.database;
        final now = DateTime.now().toIso8601String();

        expect(await db.getVersion(), 33);

        final productId = await db.insert('products', {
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

        final idA = await DatabaseService.instance.addProductBatch(
          ProductBatch(
            productId: productId,
            batchNumber: 'BATCH-A',
            barcode: '4790001234567',
            supplierName: 'Coca-Cola Beverages',
            productionDate: DateTime(2026, 10, 1),
            expiryDate: DateTime(2027, 1, 15),
            purchasePrice: 350.0,
            sellingPrice: 450.0,
            stock: 10.0,
            initialStock: 10.0,
          ),
        );
        final idB = await DatabaseService.instance.addProductBatch(
          ProductBatch(
            productId: productId,
            batchNumber: 'BATCH-B',
            barcode: '4790001234567',
            supplierName: 'Coca-Cola Beverages',
            productionDate: DateTime(2026, 11, 1),
            expiryDate: DateTime(2027, 3, 20),
            purchasePrice: 360.0,
            sellingPrice: 470.0,
            stock: 20.0,
            initialStock: 20.0,
          ),
        );
        final idC = await DatabaseService.instance.addProductBatch(
          ProductBatch(
            productId: productId,
            batchNumber: 'BATCH-C',
            barcode: '4790001234567',
            supplierName: 'Coca-Cola Beverages',
            productionDate: DateTime(2026, 12, 1),
            expiryDate: DateTime(2027, 6, 10),
            purchasePrice: 370.0,
            sellingPrice: 490.0,
            stock: 15.0,
            initialStock: 15.0,
          ),
        );

        expect(idA, isPositive);
        expect(idB, isPositive);
        expect(idC, isPositive);

        final batches = await DatabaseService.instance.getProductBatches(
          productId,
        );
        expect(batches.length, 3);
        expect(batches.map((b) => b.batchNumber).toList(), [
          'BATCH-A',
          'BATCH-B',
          'BATCH-C',
        ]);
        expect(batches.map((b) => b.sellingPrice).toList(), [
          450.0,
          470.0,
          490.0,
        ]);
        expect(batches.every((b) => b.barcode == '4790001234567'), isTrue);

        final loadedProduct = await DatabaseService.instance.getProductById(
          productId,
        );
        expect(loadedProduct!.calculatedStock, 45.0);

        // Application-level guard rejects negative stock updates
        expect(
          () => DatabaseService.instance.updateBatchStock(
            idA,
            -5.0,
            'adjustment',
          ),
          throwsArgumentError,
        );

        // Foreign key integrity: inserting batch for non-existent product fails
        await expectLater(
          db.insert('product_batches', {
            'branch_id': 1,
            'product_id': 999999,
            'batch_number': 'ORPHAN',
            'barcode': '000000',
            'stock': 5.0,
            'created_at': now,
            'updated_at': now,
          }),
          throwsA(isA<DatabaseException>()),
        );

        // Legacy non-batch product compatibility
        final legacyId = await db.insert('products', {
          'branch_id': 1,
          'name': 'Legacy Sugar 1kg',
          'base_barcode': '111222333',
          'price': 250.0,
          'stock': 30.0,
          'track_batches': 0,
          'created_at': now,
          'updated_at': now,
        });
        final legacyProduct = await DatabaseService.instance.getProductById(
          legacyId,
        );
        expect(legacyProduct!.trackBatches, isFalse);
        expect(legacyProduct.calculatedStock, 30.0);

        final fkViolations = await db.rawQuery('PRAGMA foreign_key_check;');
        expect(fkViolations, isEmpty);
      },
    );

    test(
      'Migrates realistic v32 DB with child records, negative stock, selling_price backfill, and reopens cleanly',
      () async {
        final dbPath = p.join(tempDir.path, 'quickbill.db');
        final now = DateTime.now().toIso8601String();

        final v32Db = await openDatabase(
          dbPath,
          version: 32,
          onCreate: (db, version) async {
            await db.execute(
              'CREATE TABLE branches (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, is_active INTEGER DEFAULT 1, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, synced INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0)',
            );
            await db.insert('branches', {
              'id': 1,
              'name': 'Main',
              'created_at': now,
              'updated_at': now,
            });
            await db.execute(
              'CREATE TABLE products (id INTEGER PRIMARY KEY AUTOINCREMENT, branch_id INTEGER NOT NULL DEFAULT 1, name TEXT NOT NULL, base_barcode TEXT, price REAL NOT NULL, cost_price REAL, stock REAL NOT NULL DEFAULT 0.0, min_stock REAL DEFAULT 10.0, category TEXT, unit TEXT DEFAULT \'pcs\', type TEXT DEFAULT \'product\', image_url TEXT, track_batches INTEGER DEFAULT 0, expiry_date TEXT, tax_status TEXT DEFAULT \'exempt\', custom_tax_rate REAL, supplier_id INTEGER, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, synced INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0)',
            );
            await db.execute(
              'CREATE TABLE product_batches (id INTEGER PRIMARY KEY AUTOINCREMENT, branch_id INTEGER NOT NULL DEFAULT 1, product_id INTEGER NOT NULL, batch_number TEXT NOT NULL, barcode TEXT UNIQUE NOT NULL, factory_location TEXT, supplier_name TEXT, production_date TEXT, expiry_date TEXT, purchase_date TEXT, purchase_price REAL, stock REAL NOT NULL DEFAULT 0.0, initial_stock REAL, notes TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, synced INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0, FOREIGN KEY (branch_id) REFERENCES branches(id), FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE)',
            );
            await db.execute(
              'CREATE TABLE barcode_lookup (id INTEGER PRIMARY KEY AUTOINCREMENT, barcode TEXT UNIQUE NOT NULL, product_id INTEGER NOT NULL, batch_id INTEGER, is_primary INTEGER DEFAULT 0, created_at TEXT NOT NULL, FOREIGN KEY (product_id) REFERENCES products(id), FOREIGN KEY (batch_id) REFERENCES product_batches(id))',
            );
            await db.execute(
              'CREATE TABLE sales (id INTEGER PRIMARY KEY AUTOINCREMENT, branch_id INTEGER NOT NULL DEFAULT 1, bill_number TEXT UNIQUE NOT NULL, total REAL NOT NULL, created_at TEXT NOT NULL, synced INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0)',
            );
            await db.execute(
              'CREATE TABLE sale_items (id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL, product_id INTEGER NOT NULL, batch_id INTEGER, product_name TEXT NOT NULL, quantity REAL NOT NULL, unit_price REAL NOT NULL, total REAL NOT NULL, cost_price REAL NOT NULL DEFAULT 0.0, FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE, FOREIGN KEY (product_id) REFERENCES products(id), FOREIGN KEY (batch_id) REFERENCES product_batches(id))',
            );
            await db.execute(
              'CREATE TABLE batch_stock_history (id INTEGER PRIMARY KEY AUTOINCREMENT, branch_id INTEGER NOT NULL DEFAULT 1, batch_id INTEGER NOT NULL, product_id INTEGER NOT NULL, quantity_change REAL NOT NULL, type TEXT NOT NULL, reference_id INTEGER, employee_id INTEGER, notes TEXT, created_at TEXT NOT NULL, FOREIGN KEY (branch_id) REFERENCES branches(id), FOREIGN KEY (batch_id) REFERENCES product_batches(id), FOREIGN KEY (product_id) REFERENCES products(id))',
            );
            await db.execute(
              'CREATE TABLE employees (id INTEGER PRIMARY KEY AUTOINCREMENT, branch_id INTEGER NOT NULL DEFAULT 1, name TEXT NOT NULL, pin TEXT NOT NULL, role TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, synced INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0)',
            );
            await db.execute(
              'CREATE TABLE purchases (id INTEGER PRIMARY KEY AUTOINCREMENT, branch_id INTEGER NOT NULL DEFAULT 1, total_amount REAL NOT NULL, date TEXT NOT NULL, status TEXT NOT NULL, synced INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0)',
            );
            await db.execute(
              'CREATE TABLE suppliers (id INTEGER PRIMARY KEY AUTOINCREMENT, branch_id INTEGER NOT NULL DEFAULT 1, name TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, synced INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0)',
            );
            await db.execute(
              'CREATE TABLE sync_queue (id INTEGER PRIMARY KEY AUTOINCREMENT, table_name TEXT NOT NULL, record_id INTEGER NOT NULL, operation TEXT NOT NULL, data TEXT, created_at TEXT NOT NULL, synced INTEGER DEFAULT 0)',
            );

            // Seed product, positive batch, negative-stock batch, and child records
            await db.insert('products', {
              'id': 10,
              'branch_id': 1,
              'name': 'Milk 1L',
              'base_barcode': '890123456',
              'price': 320.0,
              'cost_price': 260.0,
              'track_batches': 1,
              'created_at': now,
              'updated_at': now,
            });
            await db.insert('product_batches', {
              'id': 100,
              'branch_id': 1,
              'product_id': 10,
              'batch_number': 'OLD-B1',
              'barcode': '890123456',
              'purchase_price': 260.0,
              'stock': 12.0,
              'initial_stock': 12.0,
              'created_at': now,
              'updated_at': now,
            });
            await db.insert('product_batches', {
              'id': 101,
              'branch_id': 1,
              'product_id': 10,
              'batch_number': 'NEG-B2',
              'barcode': '890123456-NEG',
              'purchase_price': 250.0,
              'stock': -3.0,
              'initial_stock': 5.0,
              'created_at': now,
              'updated_at': now,
            });
            await db.insert('barcode_lookup', {
              'id': 1,
              'barcode': '890123456',
              'product_id': 10,
              'batch_id': 100,
              'is_primary': 1,
              'created_at': now,
            });
            await db.insert('sales', {
              'id': 50,
              'branch_id': 1,
              'bill_number': 'INV-001',
              'total': 640.0,
              'created_at': now,
            });
            await db.insert('sale_items', {
              'id': 500,
              'sale_id': 50,
              'product_id': 10,
              'batch_id': 100,
              'product_name': 'Milk 1L',
              'quantity': 2.0,
              'unit_price': 320.0,
              'total': 640.0,
              'cost_price': 260.0,
            });
            await db.insert('batch_stock_history', {
              'id': 700,
              'branch_id': 1,
              'batch_id': 100,
              'product_id': 10,
              'quantity_change': -2.0,
              'type': 'sale',
              'reference_id': 50,
              'created_at': now,
            });
          },
        );
        await v32Db.close();

        // Trigger v32 -> v33 migration
        final migratedDb = await DatabaseService.instance.database;
        expect(await migratedDb.getVersion(), 33);

        // Verify foreign key integrity
        final fkViolations = await migratedDb.rawQuery(
          'PRAGMA foreign_key_check;',
        );
        expect(fkViolations, isEmpty);

        // Verify existing batches, selling_price backfill, and negative stock preservation
        final batches = await DatabaseService.instance.getProductBatches(10);
        expect(batches.length, 2);
        final oldB1 = batches.firstWhere((b) => b.id == 100);
        final negB2 = batches.firstWhere((b) => b.id == 101);
        expect(oldB1.sellingPrice, 320.0);
        expect(oldB1.stock, 12.0);
        expect(oldB1.productionDate, isNull);
        expect(oldB1.expiryDate, isNull);
        expect(negB2.stock, -3.0); // Preserved without silent data loss

        // Verify child records preserved
        final saleItems = await migratedDb.query(
          'sale_items',
          where: 'batch_id = ?',
          whereArgs: [100],
        );
        expect(saleItems.length, 1);
        expect(saleItems.first['unit_price'], 320.0);

        final history = await migratedDb.query(
          'batch_stock_history',
          where: 'batch_id = ?',
          whereArgs: [100],
        );
        expect(history.length, 1);

        final lookup = await migratedDb.query(
          'barcode_lookup',
          where: 'batch_id = ?',
          whereArgs: [100],
        );
        expect(lookup.length, 1);

        // Insert a second batch with the SAME barcode '890123456'
        final newBatchId = await DatabaseService.instance.addProductBatch(
          ProductBatch(
            productId: 10,
            batchNumber: 'NEW-B3',
            barcode: '890123456',
            purchasePrice: 280.0,
            sellingPrice: 350.0,
            stock: 8.0,
          ),
        );
        expect(newBatchId, isPositive);

        // Reopen database after migration
        await DatabaseService.instance.close();
        final reopenedDb = await DatabaseService.instance.database;
        expect(await reopenedDb.getVersion(), 33);
        final batchesAfterReopen = await DatabaseService.instance
            .getProductBatches(10);
        expect(batchesAfterReopen.length, 3);
        expect(
          batchesAfterReopen.firstWhere((b) => b.id == newBatchId).sellingPrice,
          350.0,
        );
      },
    );

    test('Migration rollback preserves v32 state if upgrade fails', () async {
      final dbPath = p.join(tempDir.path, 'rollback_test.db');

      final db32 = await openDatabase(
        dbPath,
        version: 32,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE products (id INTEGER PRIMARY KEY, name TEXT, price REAL)',
          );
          await db.insert('products', {
            'id': 1,
            'name': 'Test',
            'price': 100.0,
          });
        },
      );
      await db32.close();

      await expectLater(
        openDatabase(
          dbPath,
          version: 33,
          onUpgrade: (db, oldVersion, newVersion) async {
            await db.execute('ALTER TABLE products ADD COLUMN temp_col TEXT');
            throw Exception('Simulated migration failure');
          },
        ),
        throwsException,
      );

      final reopened = await openDatabase(dbPath, version: 32);
      expect(await reopened.getVersion(), 32);
      final rows = await reopened.query('products');
      expect(rows.length, 1);
      expect(rows.first.containsKey('temp_col'), isFalse);
      await reopened.close();
    });
  });
}
