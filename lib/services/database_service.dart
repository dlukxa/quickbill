import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart' hide Transaction;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import '../models/product.dart';
import '../models/product_batch.dart';
import '../models/sale.dart';
import '../models/sale_item.dart';
import '../models/appointment.dart';
import '../models/custom_order.dart';
import '../models/custom_order_item.dart';
import '../models/staff_availability.dart';
import '../models/purchase_item.dart';
import '../models/cart_item.dart';
import '../models/customer.dart';
import '../models/customer_payment.dart';
import '../models/supplier.dart';
import '../models/purchase.dart';
import '../models/employee.dart';
import '../models/expense.dart';
import '../models/stock_history.dart';
import '../models/branch.dart';
import '../models/discount.dart';
import '../models/service.dart';
import '../models/price_history.dart';
import '../models/stock_expiry_item.dart';
import '../utils/tax_calculator.dart';
import 'sinhala_search_service.dart';
import 'startup_logger.dart';

class DatabaseService {
  static Database? _database;
  static const int _databaseVersion = 35;
  static final DatabaseService instance = DatabaseService._init();
  static final Map<String, List<String>> _tableColumnsCache = {};

  DatabaseService._init();

  /// Generates a globally unique 64-bit integer ID based on timestamp and randomness.
  /// Format: (millisecondsSinceEpoch * 10000) + random(0-9999).
  /// The wider random range (10,000) reduces same-millisecond collision probability
  /// across multiple POS devices from 1-in-100 to 1-in-10,000.
  /// This prevents ID collisions across multiple devices that would otherwise
  /// overwrite each other in Firestore when using SQLite's AUTOINCREMENT IDs.
  static int generateUniqueId() {
    return (DateTime.now().millisecondsSinceEpoch * 10000) +
        _random.nextInt(10000);
  }

  static final _random = Random();

  /// List of tables that sync to the cloud where we MUST guarantee unique IDs
  static const List<String> _syncedTables = [
    'branches',
    'employees',
    'products',
    'product_batches',
    'sales',
    'customers',
    'customer_payments',
    'expenses',
    'purchases',
    'purchase_items',
    'suppliers',
    'sales_returns',
    'sales_return_items',
    'stock_history',
    'batch_stock_history',
    'employee_shifts',
    'discounts',
    'package_items', // NEW
    'price_history', // NEW: Daily price change log
  ];

  /// Intercepts insert operations to securely inject globally unique IDs
  /// for tables that sync to Firestore, bypassing native AUTOINCREMENT collisions.
  Future<int> _insertWithId(
      DatabaseExecutor executor, String table, Map<String, dynamic> data,
      {ConflictAlgorithm? conflictAlgorithm}) async {
    // Sanitize data (convert Timestamps to strings for SQLite)
    var mutableData = _sanitizeData(data);

    // Check if this is a table we sync to the cloud
    if (_syncedTables.contains(table)) {
      // Inject our globally unique time-based ID if one isn't already provided (e.g., from restoreRecord)
      if (!mutableData.containsKey('id') || mutableData['id'] == null) {
        mutableData['id'] = generateUniqueId();
      }
    }

    try {
      final cols = await getTableColumns(table, executor);
      if (cols.isNotEmpty) {
        mutableData.removeWhere((key, value) => !cols.contains(key));
      }
      return await executor.insert(table, mutableData,
          conflictAlgorithm: conflictAlgorithm);
    } catch (e) {
      if (e.toString().contains('no such table: $table') ||
          e.toString().contains('no such table: price_history')) {
        debugPrint(
            '🔧 Missing table detected during insert into $table. Auto-creating table...');
        if (table == 'price_history') {
          await executor.execute('''
            CREATE TABLE IF NOT EXISTS price_history (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              product_id INTEGER NOT NULL,
              branch_id INTEGER NOT NULL DEFAULT 1,
              old_price REAL NOT NULL,
              new_price REAL NOT NULL,
              old_cost_price REAL,
              new_cost_price REAL,
              old_unit TEXT,
              new_unit TEXT,
              reason TEXT,
              changed_by TEXT,
              created_at TEXT NOT NULL,
              synced INTEGER DEFAULT 0,
              deleted INTEGER DEFAULT 0,
              FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE
            )
          ''');
          _tableColumnsCache.remove(table);
          final cols = await getTableColumns(table, executor);
          if (cols.isNotEmpty) {
            mutableData.removeWhere((key, value) => !cols.contains(key));
          }
          return await executor.insert(table, mutableData,
              conflictAlgorithm: conflictAlgorithm);
        }
      }
      if (e.toString().contains('no column named')) {
        debugPrint('⚠️ Missing column detected during insert into $table: $e.');
        _tableColumnsCache.remove(table);
        final cols = await getTableColumns(table, executor);
        if (cols.isNotEmpty) {
          mutableData.removeWhere((key, value) => !cols.contains(key));
        }
        return await executor.insert(table, mutableData,
            conflictAlgorithm: conflictAlgorithm);
      }
      rethrow;
    }
  }

  /// Safely insert or update a barcode lookup entry to avoid UNIQUE constraint violations.
  Future<void> _safeSetBarcodeLookup(DatabaseExecutor executor, String barcode,
      int productId, int? batchId) async {
    final trimmed = barcode.trim();
    if (trimmed.isEmpty) {
      if (batchId != null) {
        await executor.delete(
          'barcode_lookup',
          where: 'batch_id = ?',
          whereArgs: [batchId],
        );
      }
      return;
    }

    // Check if the barcode already exists in the lookup table
    final existing = await executor.query(
      'barcode_lookup',
      where: 'barcode = ?',
      whereArgs: [trimmed],
      limit: 1,
    );

    if (existing.isEmpty) {
      // Barcode is completely new:
      // If we are updating a batch, it might already have a row with a different barcode,
      // so check if there is an existing row for this batch_id and update it, otherwise insert.
      int updatedRows = 0;
      if (batchId != null) {
        updatedRows = await executor.update(
          'barcode_lookup',
          {
            'barcode': trimmed,
            'product_id': productId,
            'is_primary': 0,
            'created_at': DateTime.now().toIso8601String(),
          },
          where: 'batch_id = ?',
          whereArgs: [batchId],
        );
      }
      if (updatedRows == 0) {
        await _insertWithId(executor, 'barcode_lookup', {
          'barcode': trimmed,
          'product_id': productId,
          'batch_id': batchId,
          'is_primary': batchId == null ? 1 : 0,
          'created_at': DateTime.now().toIso8601String(),
        });
      }
    } else {
      // Barcode already exists!
      final existingProductId = existing.first['product_id'] as int;

      if (existingProductId == productId) {
        // Same product: keep primary product barcode mapping (batch_id = NULL) intact
        // so multiple batches can share the same product barcode.
      } else {
        // Different product! Skip to avoid constraint violations and cross-product barcode issues.
        // Only log meaningful barcodes (avoids thousands of logcat writes for '0'/'1'/'2'/'3' placeholders).
        if (trimmed.length >= 4) {
          debugPrint(
              "⚠️ Barcode '$trimmed' is already mapped to product ID $existingProductId, skipping lookup insert.");
        }
      }
    }
  }

  /// Recursively converts Firestore Timestamps to ISO 8601 strings for SQLite storage.
  Map<String, dynamic> _sanitizeData(Map<String, dynamic> data) {
    final Map<String, dynamic> sanitized = {};
    data.forEach((key, value) {
      if (value is Timestamp) {
        sanitized[key] = value.toDate().toIso8601String();
      } else if (value is Map<String, dynamic>) {
        sanitized[key] = _sanitizeData(value);
      } else if (value is List) {
        sanitized[key] = value.map((e) {
          if (e is Map<String, dynamic>) return _sanitizeData(e);
          if (e is Timestamp) return e.toDate().toIso8601String();
          if (e is bool) return e ? 1 : 0;
          return e;
        }).toList();
      } else if (value is bool) {
        sanitized[key] = value ? 1 : 0;
      } else {
        sanitized[key] = value;
      }
    });
    return sanitized;
  }

  static Future<Database>? _initDbFuture;
  static bool _integrityChecked = false;

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) {
      if (!_integrityChecked) {
        _integrityChecked = true;
        await _ensureSchemaIntegrity(_database!);
      }
      return _database!;
    }

    if (_initDbFuture != null) {
      final db = await _initDbFuture!;
      if (db.isOpen) {
        _database = db;
        if (!_integrityChecked) {
          _integrityChecked = true;
          await _ensureSchemaIntegrity(_database!);
        }
        return db;
      } else {
        // The cached future contains a closed database (can happen during hot reload after restore)
        _initDbFuture = null;
      }
    }

    _initDbFuture = _initDatabase();
    _database = await _initDbFuture!;
    _integrityChecked = true;
    return _database!;
  }

  Future<Database> _initDatabase() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      if (Platform.isWindows) {
        try {
          open.overrideFor(OperatingSystem.windows, () {
            final exeDir = File(Platform.resolvedExecutable).parent.path;
            final localDll = File('$exeDir\\sqlite3.dll');
            if (localDll.existsSync()) {
              return DynamicLibrary.open(localDll.path);
            }
            return DynamicLibrary.open('sqlite3.dll');
          });
        } catch (e) {
          debugPrint('DatabaseService: open.overrideFor notice: $e');
        }
      }
      databaseFactory = databaseFactoryFfi;
      try {
        sqfliteFfiInit();
      } catch (e) {
        debugPrint('DatabaseService: sqfliteFfiInit notice: $e');
      }

      // Explicitly isolate SQLite database storage inside user application support directory
      // (e.g. %APPDATA%/quickbill/databases on Windows) to prevent 'Access Denied' permissions errors
      // when the application is installed in 'C:\Program Files\QuickBill POS'.
      try {
        final appSupportDir = await getApplicationSupportDirectory();
        final dbDir = Directory(join(appSupportDir.path, 'databases'));
        if (!dbDir.existsSync()) {
          dbDir.createSync(recursive: true);
        }
        await databaseFactory.setDatabasesPath(dbDir.path);
      } catch (_) {
        // In headless unit test runners where binding is not pre-warmed,
        // fallback gracefully to the default databaseFactory path.
      }
    }
    final dbPath = await databaseFactory.getDatabasesPath();
    final path = join(dbPath, 'quickbill.db');
    StartupLogger.log('DatabaseService: Initializing SQLite database...');
    StartupLogger.log('DatabaseService: Database file path: $path');

    return await openDatabase(
      path,
      version: _databaseVersion,
      onConfigure: (db) async {
        try {
          await db.rawQuery('PRAGMA journal_mode=WAL;');
          // WAL-safe low-RAM & anti-freeze tuning for low-end shop PCs:
          // - synchronous=NORMAL: 5-10x faster disk commits without fsync UI stalls
          // - busy_timeout=5000: avoids transient lock errors during background sync
          // - cache_size=-4000: caps SQLite RAM cache at ~4 MB
          // - temp_store=FILE: uses disk storage for ORDER BY / GROUP BY temp tables instead of RAM
          // - wal_autocheckpoint=500: keeps WAL compact on disk
          await db.execute('PRAGMA synchronous = NORMAL;');
          await db.execute('PRAGMA busy_timeout = 5000;');
          await db.execute('PRAGMA cache_size = -4000;');
          await db.execute('PRAGMA temp_store = FILE;');
          await db.execute('PRAGMA wal_autocheckpoint = 500;');
        } catch (e) {
          debugPrint('DatabaseService: Failed to configure SQLite PRAGMAs: $e');
        }
        // Enable Foreign Key enforcement — SQLite does NOT enforce them by default.
        // Skip during an active schema upgrade (0 < user_version < _databaseVersion)
        // so table-rebuild migrations can drop/rename parent tables safely, then
        // re-enable in onOpen.
        try {
          final currentVer = Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version;')) ?? 0;
          if (currentVer == 0 || currentVer >= _databaseVersion) {
            await db.execute('PRAGMA foreign_keys = ON;');
          }
        } catch (e) {
          debugPrint('DatabaseService: Failed to enable foreign keys: $e');
        }
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onOpen: (db) async {
        await db.execute('PRAGMA foreign_keys = ON;');
        StartupLogger.log(
            'DatabaseService: Database opened successfully at: $path (version: ${await db.getVersion()})');
        // Run a quick integrity check on startup to detect corruption early.
        // This catches damage from battery death, OS force-kills, or storage errors
        // before the app silently operates on corrupted data.
        try {
          final result = await db.rawQuery('PRAGMA quick_check;');
          final status = result.first.values.first as String;
          if (status != 'ok') {
            debugPrint('⚠️ DATABASE INTEGRITY WARNING: $result');
          } else {
            debugPrint('✅ Database integrity check passed.');
          }
        } catch (e) {
          debugPrint('⚠️ Database integrity check failed: $e');
        }

        // Self-healing check: ensure all expected table columns exist
        await _ensureSchemaIntegrity(db);

        // Ensure composite indexes for fast disk-backed queries on large catalogs/histories
        try {
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_products_branch_deleted ON products(branch_id, deleted)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_sales_branch_deleted_created ON sales(branch_id, deleted, created_at DESC)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_sale_items_product_id ON sale_items(product_id)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_stock_history_created ON stock_history(created_at DESC)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_expenses_branch_date ON expenses(branch_id, date DESC)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_product_batches_prod_del_stock ON product_batches(product_id, deleted, stock)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_sales_returns_branch_date ON sales_returns(branch_id, return_date DESC)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_customer_payments_cust_date ON customer_payments(customer_id, payment_date DESC)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_purchases_branch_deleted_date ON purchases(branch_id, deleted, date DESC)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_batch_stock_history_branch_created ON batch_stock_history(branch_id, created_at DESC)');
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_price_history_branch_deleted_created ON price_history(branch_id, deleted, created_at DESC)');
        } catch (e) {
          debugPrint('⚠️ Composite index creation notice: $e');
        }

        // Fix SQLite Foreign Key constraint for services (which use product_id = 999999999)
        try {
          await db.execute('''
            INSERT OR IGNORE INTO products 
            (id, branch_id, name, price, created_at, updated_at, deleted, synced) 
            VALUES 
            (999999999, 1, 'System Service Placeholder', 0, '${DateTime.now().toIso8601String()}', '${DateTime.now().toIso8601String()}', 1, 1)
          ''');
        } catch (e) {
          debugPrint('⚠️ Failed to insert dummy product for services: $e');
        }

        // AUTO-HEAL: If we have an authenticated user but zero products,
        // the database is likely empty from a failed sync (boolean corruption).
        // Clear last_pull_timestamp so the next sync downloads everything.
        try {
          final count = Sqflite.firstIntValue(
                await db.rawQuery(
                    'SELECT COUNT(*) FROM products WHERE deleted = 0'),
              ) ??
              0;
          if (count == 0) {
            final prefs = await SharedPreferences.getInstance();
            final hadTimestamp = prefs.getString('last_pull_timestamp');
            if (hadTimestamp != null) {
              await prefs.remove('last_pull_timestamp');
              debugPrint(
                  '🔄 AUTO-HEAL: Products table empty, cleared last_pull_timestamp to force full re-sync.');
            }
          }
        } catch (e) {
          debugPrint('Auto-heal check error (non-fatal): $e');
        }
      },
    );
  }

  /// Wipe all data from all tables.
  /// IMPORTANT: Delete child tables first to respect foreign key constraints,
  /// then delete parent tables. This prevents FK violation errors.
  Future<void> clearAllData() async {
    final db = await database;
    await db.transaction((txn) async {
      // Child/junction tables first (they reference parent tables via FK)
      await txn.delete('sale_items');
      await txn.delete('sales_return_items');
      await txn.delete('purchase_items');
      await txn.delete('package_items');
      await txn.delete('customer_payments');
      await txn.delete('barcode_lookup');
      await txn.delete('batch_stock_history');
      await txn.delete('stock_history');
      await txn.delete('employee_shifts');
      // Parent tables
      await txn.delete('sales_returns');
      await txn.delete('sales');
      await txn.delete('purchases');
      await txn.delete('expenses');
      await txn.delete('discounts');
      await txn.delete('product_batches');
      await txn.delete('products');
      await txn.delete('customers');
      await txn.delete('suppliers');
      await txn.delete('employees');
      await txn.delete('branches');
      // System tables
      await txn.delete('sync_queue');
      debugPrint('🗑️ All 21 database tables cleared.');
    });

    // Also clear the last sync timestamp so the next sync pulls everything from scratch
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('last_pull_timestamp');
      debugPrint('🗑️ Cleared last_pull_timestamp from SharedPreferences.');
    } catch (e) {
      debugPrint('Error clearing last_pull_timestamp: $e');
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    StartupLogger.log(
        'DatabaseService: Creating initial database schema (v$version)');
    // Sync queue table first to allow seeding other tables to log to it
    await db.execute('''
      CREATE TABLE sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        table_name TEXT NOT NULL,
        record_id INTEGER NOT NULL,
        operation TEXT NOT NULL,
        data TEXT,
        created_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0
      )
    ''');
    await db
        .execute('CREATE INDEX idx_sync_queue_synced ON sync_queue(synced)');

    // Branches table
    await db.execute('''
      CREATE TABLE branches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        address TEXT,
        phone TEXT,
        business_type TEXT,
        operating_hours TEXT,
        bill_prefix TEXT,
        inventory_source_branch_id INTEGER,
        is_active INTEGER DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0
      )
    ''');

    // Seed default branch
    final String timestamp = DateTime.now().toIso8601String();
    await _insertWithId(db, 'branches', {
      'id': 1,
      'name': 'Main Branch',
      'is_active': 1,
      'created_at': timestamp,
      'updated_at': timestamp,
    });

    // Products table
    await db.execute('''
      CREATE TABLE products (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        name TEXT NOT NULL,
        name_sinhala TEXT,
        name_english TEXT,
        search_aliases TEXT,
        normalized_terms TEXT,
        base_barcode TEXT,
        price REAL NOT NULL,
        wholesale_price REAL,
        cost_price REAL,
        stock REAL NOT NULL DEFAULT 0.0,
        min_stock REAL DEFAULT 10.0,
        category TEXT,
        unit TEXT DEFAULT 'pcs',
        type TEXT DEFAULT 'product',
        image_url TEXT,
        track_batches INTEGER DEFAULT 0,
        production_date TEXT,
        expiry_date TEXT,
        tax_status TEXT DEFAULT 'exempt',
        custom_tax_rate REAL,
        supplier_id INTEGER REFERENCES suppliers(id),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id)
      )
    ''');

    // Product Batches table
    await db.execute('''
      CREATE TABLE product_batches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        product_id INTEGER NOT NULL,
        batch_number TEXT NOT NULL,
        barcode TEXT NOT NULL,
        factory_location TEXT,
        supplier_name TEXT,
        production_date TEXT,
        expiry_date TEXT,
        purchase_date TEXT,
        purchase_price REAL,
        selling_price REAL,
        discount_value REAL DEFAULT 0.0,
        discount_type TEXT DEFAULT 'fixed',
        stock REAL NOT NULL DEFAULT 0.0,
        initial_stock REAL,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id),
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE
      )
    ''');

    // Barcode Lookup table
    await db.execute('''
      CREATE TABLE barcode_lookup (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        barcode TEXT UNIQUE NOT NULL,
        product_id INTEGER NOT NULL,
        batch_id INTEGER,
        is_primary INTEGER DEFAULT 0,
        created_at TEXT NOT NULL,
        FOREIGN KEY (product_id) REFERENCES products(id),
        FOREIGN KEY (batch_id) REFERENCES product_batches(id)
      )
    ''');

    // Sales table
    await db.execute('''
      CREATE TABLE sales (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        bill_number TEXT UNIQUE NOT NULL,
        total REAL NOT NULL,
        discount REAL DEFAULT 0,
        tax REAL DEFAULT 0,
        service_charge REAL DEFAULT 0.0,
        taxable_amount REAL DEFAULT 0.0,
        tax_exempt_amount REAL DEFAULT 0.0,
        tax_zero_rated_amount REAL DEFAULT 0.0,
        is_vat_enabled INTEGER DEFAULT 0,
        vat_rate REAL DEFAULT 0.0,
        pricing_type TEXT DEFAULT 'inclusive',
        invoice_type TEXT DEFAULT 'normal',
        customer_tin TEXT,
        customer_vat_number TEXT,
        items_count INTEGER,
        payment_method TEXT DEFAULT 'cash',
        customer_id INTEGER,
        customer_name TEXT,
        customer_phone TEXT,
        notes TEXT,
        employee_id INTEGER,
        cashier_name TEXT,
        appointment_id INTEGER,
        custom_order_id INTEGER,
        created_at TEXT NOT NULL,
        server_timestamp TEXT,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id)
      )
    ''');

    // Sale items table (with batch support)
    await db.execute('''
      CREATE TABLE sale_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sale_id INTEGER NOT NULL,
        product_id INTEGER NOT NULL,
        batch_id INTEGER,
        item_type TEXT DEFAULT 'product',
        service_id INTEGER,
        product_name TEXT NOT NULL,
        batch_number TEXT,
        quantity REAL NOT NULL,
        unit_price REAL NOT NULL,
        total REAL NOT NULL,
        cost_price REAL NOT NULL DEFAULT 0.0,
        discount REAL DEFAULT 0.0,
        tax_status TEXT DEFAULT 'exempt',
        tax_rate REAL DEFAULT 0.0,
        tax_amount REAL DEFAULT 0.0,
        taxable_amount REAL DEFAULT 0.0,
        FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE,
        FOREIGN KEY (product_id) REFERENCES products(id),
        FOREIGN KEY (batch_id) REFERENCES product_batches(id)
      )
    ''');

    // Stock history table (original)
    await db.execute('''
      CREATE TABLE stock_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        product_id INTEGER NOT NULL,
        quantity_change REAL NOT NULL,
        type TEXT NOT NULL,
        reference_id INTEGER,
        employee_id INTEGER,
        notes TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (branch_id) REFERENCES branches(id),
        FOREIGN KEY (product_id) REFERENCES products(id)
      )
    ''');

    // Employees table
    await db.execute('''
      CREATE TABLE employees (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        name TEXT NOT NULL,
        pin TEXT NOT NULL,
        role TEXT NOT NULL,
        status TEXT DEFAULT 'active',
        permissions TEXT,
        staff_id TEXT,
        must_change_password INTEGER DEFAULT 0,
        last_device_id TEXT,
        skill_service_ids TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id)
      )
    ''');

    // Seed initial admin if not exists
    final adminCheck =
        await db.query('employees', where: 'id = ?', whereArgs: [1]);
    if (adminCheck.isEmpty) {
      final String timestamp = DateTime.now().toIso8601String();
      await _insertWithId(db, 'employees', {
        'id': 1,
        'name': 'Shop Owner',
        'pin': '1234', // Default, should be changed
        'role': 'owner',
        'status': 'active',
        'permissions': null, // Owner has full permissions
        'created_at': timestamp,
        'updated_at': timestamp,
        'synced': 0,
        'deleted': 0
      });
      // Register with sync queue
      await _insertWithId(db, 'sync_queue', {
        'table_name': 'employees',
        'record_id': 1,
        'operation': 'INSERT',
        'created_at': timestamp,
        'synced': 0,
      });
    }

    // Employee Shifts table
    await db.execute('''
      CREATE TABLE employee_shifts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        employee_id INTEGER NOT NULL,
        clock_in TEXT NOT NULL,
        clock_out TEXT,
        sales_count INTEGER DEFAULT 0,
        sales_total REAL DEFAULT 0,
        cash_collected REAL DEFAULT 0,
        created_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        FOREIGN KEY (employee_id) REFERENCES employees(id)
      )
    ''');

    // Batch Stock history table
    await db.execute('''
      CREATE TABLE batch_stock_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        batch_id INTEGER NOT NULL,
        product_id INTEGER NOT NULL,
        quantity_change REAL NOT NULL,
        type TEXT NOT NULL,
        reference_id INTEGER,
        employee_id INTEGER,
        notes TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (branch_id) REFERENCES branches(id),
        FOREIGN KEY (batch_id) REFERENCES product_batches(id),
        FOREIGN KEY (product_id) REFERENCES products(id)
      )
    ''');

    // Customers table
    await db.execute('''
      CREATE TABLE customers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        name TEXT NOT NULL,
        phone TEXT,
        address TEXT,
        total_debt REAL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id)
      )
    ''');

    // Customer payments table
    await db.execute('''
      CREATE TABLE customer_payments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        payment_date TEXT NOT NULL,
        note TEXT,
        synced INTEGER DEFAULT 0,
        FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE CASCADE
      )
    ''');

    // Suppliers table
    await db.execute('''
      CREATE TABLE suppliers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        name TEXT NOT NULL,
        phone TEXT,
        address TEXT,
        category TEXT,
        notes TEXT,
        provided_items TEXT,
        total_pending REAL DEFAULT 0.0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id)
      )''');

    // Purchases table
    await db.execute('''
      CREATE TABLE purchases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        supplier_id INTEGER REFERENCES suppliers(id),
        total_amount REAL NOT NULL,
        date TEXT NOT NULL,
        status TEXT NOT NULL,
        notes TEXT,
        employee_id INTEGER,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id)
      )''');

    // Purchase Items table
    await db.execute('''
      CREATE TABLE purchase_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        purchase_id INTEGER REFERENCES purchases(id),
        product_id INTEGER REFERENCES products(id),
        product_name TEXT NOT NULL,
        quantity REAL NOT NULL,
        received_quantity REAL,
        cost_price REAL NOT NULL,
        selling_price REAL,
        barcode TEXT,
        batch_number TEXT,
        production_date TEXT,
        expiry_date TEXT
      )''');

    // Create indexes
    await db.execute(
        'CREATE INDEX idx_products_base_barcode ON products(base_barcode)');
    await db.execute(
        'CREATE INDEX idx_products_name ON products(name COLLATE NOCASE)');
    await db
        .execute('CREATE INDEX idx_products_category ON products(category)');
    await db.execute(
        'CREATE INDEX idx_products_track_batches ON products(track_batches)');
    await db
        .execute('CREATE INDEX idx_products_expiry ON products(expiry_date)');
    await db.execute('CREATE INDEX idx_products_synced ON products(synced)');
    await db.execute(
        'CREATE INDEX idx_product_batches_product_id ON product_batches(product_id)');
    await db.execute(
        'CREATE INDEX idx_product_batches_barcode ON product_batches(barcode)');
    await db.execute(
        'CREATE INDEX idx_product_batches_expiry ON product_batches(expiry_date)');
    await db.execute(
        'CREATE INDEX idx_product_batches_branch_id ON product_batches(branch_id)');
    await db.execute(
        'CREATE UNIQUE INDEX idx_product_batches_unique_active ON product_batches(branch_id, product_id, batch_number) WHERE deleted = 0');
    await db.execute(
        'CREATE INDEX idx_barcode_lookup_barcode ON barcode_lookup(barcode)');
    await db.execute(
        'CREATE INDEX idx_barcode_lookup_product_id ON barcode_lookup(product_id)');
    await db.execute('CREATE INDEX idx_sales_created_at ON sales(created_at)');
    await db.execute('CREATE INDEX idx_sales_synced ON sales(synced)');
    await db.execute(
        'CREATE INDEX idx_product_batches_synced ON product_batches(synced)');
    await db
        .execute('CREATE INDEX idx_sale_items_sale_id ON sale_items(sale_id)');
    await db.execute(
        'CREATE INDEX idx_sale_items_batch_id ON sale_items(batch_id)');
    await db.execute(
        'CREATE INDEX idx_stock_history_product_id ON stock_history(product_id)');
    await db.execute(
        'CREATE INDEX idx_batch_stock_history_batch_id ON batch_stock_history(batch_id)');
    await db.execute('CREATE INDEX idx_customers_name ON customers(name)');
    await db.execute('CREATE INDEX idx_customers_phone ON customers(phone)');
    await db.execute('CREATE INDEX idx_customers_synced ON customers(synced)');
    await db.execute(
        'CREATE INDEX idx_customer_payments_customer_id ON customer_payments(customer_id)');
    await db
        .execute('CREATE INDEX idx_sales_customer_id ON sales(customer_id)');
    await db.execute('CREATE INDEX idx_suppliers_name ON suppliers(name)');
    await db.execute(
        'CREATE INDEX idx_purchases_supplier_id ON purchases(supplier_id)');
    await db.execute(
        'CREATE INDEX idx_purchase_items_purchase_id ON purchase_items(purchase_id)');

    // Expenses table
    await db.execute('''
      CREATE TABLE expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        category TEXT NOT NULL,
        amount REAL NOT NULL,
        note TEXT,
        date TEXT NOT NULL,
        employee_id INTEGER,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id)
      )
    ''');
    await db.execute('CREATE INDEX idx_expenses_date ON expenses(date)');
    await db
        .execute('CREATE INDEX idx_expenses_category ON expenses(category)');

    // Sales Returns table
    await db.execute('''
      CREATE TABLE sales_returns (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        sale_id INTEGER NOT NULL,
        return_date TEXT NOT NULL,
        refund_amount REAL NOT NULL,
        refund_type TEXT NOT NULL,
        reason TEXT,
        employee_id INTEGER,
        synced INTEGER DEFAULT 0,
        server_timestamp TEXT,
        FOREIGN KEY (branch_id) REFERENCES branches(id),
        FOREIGN KEY (sale_id) REFERENCES sales(id)
      )
    ''');

    // Sales Return Items table
    await db.execute('''
      CREATE TABLE sales_return_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        return_id INTEGER NOT NULL,
        product_id INTEGER NOT NULL,
        batch_id INTEGER,
        quantity REAL NOT NULL,
        refund_amount REAL NOT NULL,
        condition TEXT NOT NULL,
        FOREIGN KEY (return_id) REFERENCES sales_returns(id) ON DELETE CASCADE,
        FOREIGN KEY (product_id) REFERENCES products(id),
        FOREIGN KEY (batch_id) REFERENCES product_batches(id)
      )
    ''');

    await db.execute(
        'CREATE INDEX idx_sales_returns_sale_id ON sales_returns(sale_id)');
    await db.execute(
        'CREATE INDEX idx_sales_return_items_return_id ON sales_return_items(return_id)');

    // Package Items table
    await db.execute('''
      CREATE TABLE package_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        package_id INTEGER NOT NULL,
        component_id INTEGER NOT NULL,
        quantity REAL NOT NULL DEFAULT 1.0,
        created_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        FOREIGN KEY (package_id) REFERENCES products(id) ON DELETE CASCADE,
        FOREIGN KEY (component_id) REFERENCES products(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_package_items_package_id ON package_items(package_id)');

    // Discounts table
    await db.execute('''
      CREATE TABLE discounts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        product_id INTEGER,
        category TEXT,
        discount_value REAL NOT NULL,
        discount_type TEXT NOT NULL,
        start_date TEXT NOT NULL,
        end_date TEXT NOT NULL,
        is_clearance INTEGER DEFAULT 0,
        is_active INTEGER DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id),
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_discounts_product_id ON discounts(product_id)');
    await db.execute(
        'CREATE INDEX idx_discounts_dates ON discounts(start_date, end_date)');

    // New Multi-Vertical Tables
    await db.execute('''
      CREATE TABLE services (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        name TEXT NOT NULL,
        category TEXT,
        price REAL NOT NULL,
        duration_minutes INTEGER DEFAULT 30,
        requires_booking INTEGER DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE appointments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        customer_id INTEGER,
        employee_id INTEGER,
        service_ids TEXT NOT NULL,
        scheduled_start TEXT NOT NULL,
        scheduled_end TEXT NOT NULL,
        status TEXT DEFAULT 'booked',
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id),
        FOREIGN KEY (customer_id) REFERENCES customers(id),
        FOREIGN KEY (employee_id) REFERENCES employees(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE staff_availability (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        employee_id INTEGER NOT NULL,
        day_of_week INTEGER NOT NULL,
        start_time TEXT,
        end_time TEXT,
        is_off_day INTEGER DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (employee_id) REFERENCES employees(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE custom_orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        branch_id INTEGER NOT NULL DEFAULT 1,
        customer_id INTEGER,
        due_date TEXT NOT NULL,
        deposit_amount REAL DEFAULT 0,
        deposit_paid INTEGER DEFAULT 0,
        total_amount REAL NOT NULL,
        status TEXT DEFAULT 'placed',
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (branch_id) REFERENCES branches(id),
        FOREIGN KEY (customer_id) REFERENCES customers(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE custom_order_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id INTEGER NOT NULL,
        description TEXT NOT NULL,
        quantity REAL NOT NULL,
        unit_price REAL NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (order_id) REFERENCES custom_orders(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE price_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER NOT NULL,
        branch_id INTEGER NOT NULL DEFAULT 1,
        old_price REAL NOT NULL,
        new_price REAL NOT NULL,
        old_cost_price REAL,
        new_cost_price REAL,
        old_unit TEXT,
        new_unit TEXT,
        reason TEXT,
        changed_by TEXT,
        created_at TEXT NOT NULL,
        synced INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    StartupLogger.log(
        'DatabaseService: Starting schema migration from v$oldVersion to v$newVersion');
    if (oldVersion < 35) {
      debugPrint('🚀 Migrating to Database v35: Adding production_date to products');
      try {
        await db.execute('ALTER TABLE products ADD COLUMN production_date TEXT');
      } catch (e) {
        debugPrint('⚠️ products.production_date may already exist: $e');
      }
    }
    if (oldVersion < 34) {
      debugPrint('🚀 Migrating to Database v34: Adding wholesale_price to products');
      try {
        await db.execute('ALTER TABLE products ADD COLUMN wholesale_price REAL');
      } catch (e) {
        debugPrint('⚠️ products.wholesale_price may already exist: $e');
      }
    }
    if (oldVersion < 33) {
      debugPrint(
          '🚀 Migrating to Database v33: Multi-batch shared barcode & batch selling_price');
      try {
        await db.execute('''
          CREATE TABLE product_batches_new (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            branch_id INTEGER NOT NULL DEFAULT 1,
            product_id INTEGER NOT NULL,
            batch_number TEXT NOT NULL,
            barcode TEXT NOT NULL,
            factory_location TEXT,
            supplier_name TEXT,
            production_date TEXT,
            expiry_date TEXT,
            purchase_date TEXT,
            purchase_price REAL,
            selling_price REAL,
            stock REAL NOT NULL DEFAULT 0.0,
            initial_stock REAL,
            notes TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            synced INTEGER DEFAULT 0,
            deleted INTEGER DEFAULT 0,
            FOREIGN KEY (branch_id) REFERENCES branches(id),
            FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE
          )
        ''');

        await db.execute('''
          INSERT INTO product_batches_new (
            id, branch_id, product_id, batch_number, barcode,
            factory_location, supplier_name, production_date, expiry_date,
            purchase_date, purchase_price, selling_price, stock, initial_stock,
            notes, created_at, updated_at, synced, deleted
          )
          SELECT
            b.id,
            COALESCE(b.branch_id, 1),
            b.product_id,
            b.batch_number,
            b.barcode,
            b.factory_location,
            b.supplier_name,
            b.production_date,
            b.expiry_date,
            b.purchase_date,
            b.purchase_price,
            (SELECT p.price FROM products p WHERE p.id = b.product_id),
            b.stock,
            b.initial_stock,
            b.notes,
            b.created_at,
            b.updated_at,
            b.synced,
            b.deleted
          FROM product_batches b
        ''');

        await db.execute('DROP TABLE product_batches');
        await db.execute(
            'ALTER TABLE product_batches_new RENAME TO product_batches');

        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_product_batches_product_id ON product_batches(product_id)');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_product_batches_barcode ON product_batches(barcode)');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_product_batches_expiry ON product_batches(expiry_date)');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_product_batches_synced ON product_batches(synced)');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_product_batches_branch_id ON product_batches(branch_id)');
        await db.execute(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_product_batches_unique_active ON product_batches(branch_id, product_id, batch_number) WHERE deleted = 0');
      } catch (e) {
        debugPrint('⚠️ v33 product_batches migration error: $e');
        rethrow;
      }
    }

    if (oldVersion < 32) {
      debugPrint(
          '🚀 Migrating to Database v32: Resetting products tax_status to exempt for opt-in VAT');
      try {
        await db.execute(
            "UPDATE products SET tax_status = 'exempt' WHERE tax_status = 'taxable' OR tax_status IS NULL");
      } catch (e) {
        debugPrint('⚠️ products update tax_status error: $e');
      }
    }

    if (oldVersion < 31) {
      debugPrint(
          '🚀 Migrating to Database v31: Adding Sri Lanka VAT and Tax fields');
      // Products table
      try {
        await db.execute(
            "ALTER TABLE products ADD COLUMN tax_status TEXT DEFAULT 'exempt'");
      } catch (e) {
        debugPrint('⚠️ products.tax_status may already exist: $e');
      }
      try {
        await db
            .execute("ALTER TABLE products ADD COLUMN custom_tax_rate REAL");
      } catch (e) {
        debugPrint('⚠️ products.custom_tax_rate may already exist: $e');
      }

      // Sales table
      try {
        await db.execute(
            "ALTER TABLE sales ADD COLUMN taxable_amount REAL DEFAULT 0.0");
      } catch (e) {
        debugPrint('⚠️ sales.taxable_amount may already exist: $e');
      }
      try {
        await db.execute(
            "ALTER TABLE sales ADD COLUMN tax_exempt_amount REAL DEFAULT 0.0");
      } catch (e) {
        debugPrint('⚠️ sales.tax_exempt_amount may already exist: $e');
      }
      try {
        await db.execute(
            "ALTER TABLE sales ADD COLUMN tax_zero_rated_amount REAL DEFAULT 0.0");
      } catch (e) {
        debugPrint('⚠️ sales.tax_zero_rated_amount may already exist: $e');
      }
      try {
        await db.execute(
            "ALTER TABLE sales ADD COLUMN is_vat_enabled INTEGER DEFAULT 0");
      } catch (e) {
        debugPrint('⚠️ sales.is_vat_enabled may already exist: $e');
      }
      try {
        await db
            .execute("ALTER TABLE sales ADD COLUMN vat_rate REAL DEFAULT 0.0");
      } catch (e) {
        debugPrint('⚠️ sales.vat_rate may already exist: $e');
      }
      try {
        await db.execute(
            "ALTER TABLE sales ADD COLUMN pricing_type TEXT DEFAULT 'inclusive'");
      } catch (e) {
        debugPrint('⚠️ sales.pricing_type may already exist: $e');
      }
      try {
        await db.execute(
            "ALTER TABLE sales ADD COLUMN invoice_type TEXT DEFAULT 'normal'");
      } catch (e) {
        debugPrint('⚠️ sales.invoice_type may already exist: $e');
      }
      try {
        await db.execute("ALTER TABLE sales ADD COLUMN customer_tin TEXT");
      } catch (e) {
        debugPrint('⚠️ sales.customer_tin may already exist: $e');
      }
      try {
        await db
            .execute("ALTER TABLE sales ADD COLUMN customer_vat_number TEXT");
      } catch (e) {
        debugPrint('⚠️ sales.customer_vat_number may already exist: $e');
      }

      // Sale Items table
      try {
        await db.execute(
            "ALTER TABLE sale_items ADD COLUMN tax_status TEXT DEFAULT 'exempt'");
      } catch (e) {
        debugPrint('⚠️ sale_items.tax_status may already exist: $e');
      }
      try {
        await db.execute(
            "ALTER TABLE sale_items ADD COLUMN tax_rate REAL DEFAULT 0.0");
      } catch (e) {
        debugPrint('⚠️ sale_items.tax_rate may already exist: $e');
      }
      try {
        await db.execute(
            "ALTER TABLE sale_items ADD COLUMN tax_amount REAL DEFAULT 0.0");
      } catch (e) {
        debugPrint('⚠️ sale_items.tax_amount may already exist: $e');
      }
      try {
        await db.execute(
            "ALTER TABLE sale_items ADD COLUMN taxable_amount REAL DEFAULT 0.0");
      } catch (e) {
        debugPrint('⚠️ sale_items.taxable_amount may already exist: $e');
      }
    }

    if (oldVersion < 30) {
      debugPrint(
          '🚀 Migrating to Database v30: Adding expiry_date to products table');
      try {
        await db.execute('ALTER TABLE products ADD COLUMN expiry_date TEXT');
      } catch (e) {
        debugPrint('⚠️ products.expiry_date may already exist: $e');
      }
      try {
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_products_expiry ON products(expiry_date)');
      } catch (e) {
        debugPrint('⚠️ idx_products_expiry may already exist: $e');
      }
    }

    if (oldVersion < 29) {
      debugPrint(
          '🚀 Migrating to Database v29: Adding Sinhala, English, and Search Aliases columns to products table');
      try {
        await db.execute('ALTER TABLE products ADD COLUMN name_sinhala TEXT');
      } catch (e) {
        debugPrint('⚠️ products.name_sinhala may already exist: $e');
      }
      try {
        await db.execute('ALTER TABLE products ADD COLUMN name_english TEXT');
      } catch (e) {
        debugPrint('⚠️ products.name_english may already exist: $e');
      }
      try {
        await db.execute('ALTER TABLE products ADD COLUMN search_aliases TEXT');
      } catch (e) {
        debugPrint('⚠️ products.search_aliases may already exist: $e');
      }
      try {
        await db
            .execute('ALTER TABLE products ADD COLUMN normalized_terms TEXT');
      } catch (e) {
        debugPrint('⚠️ products.normalized_terms may already exist: $e');
      }
    }

    if (oldVersion < 28) {
      debugPrint('🚀 Migrating to Database v28: Adding missing schema columns');

      // Products table
      try {
        await db.execute(
            "ALTER TABLE products ADD COLUMN type TEXT DEFAULT 'product'");
      } catch (e) {
        debugPrint('⚠️ products.type may already exist: $e');
      }
      try {
        await db.execute('ALTER TABLE products ADD COLUMN image_url TEXT');
      } catch (e) {
        debugPrint('⚠️ products.image_url may already exist: $e');
      }

      // Employees table
      try {
        await db.execute('ALTER TABLE employees ADD COLUMN staff_id TEXT');
      } catch (e) {
        debugPrint('⚠️ employees.staff_id may already exist: $e');
      }
      try {
        await db.execute(
            'ALTER TABLE employees ADD COLUMN must_change_password INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint('⚠️ employees.must_change_password may already exist: $e');
      }

      // Purchases table
      try {
        await db
            .execute('ALTER TABLE purchases ADD COLUMN employee_id INTEGER');
      } catch (e) {
        debugPrint('⚠️ purchases.employee_id may already exist: $e');
      }
    }

    if (oldVersion < 27) {
      // Force a full re-sync for devices that ran the v26 migration
      // but didn't get the last_pull_timestamp clear.
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('last_pull_timestamp');
        debugPrint(
            '✅ Migration v27: Cleared last_pull_timestamp to force full re-sync.');
      } catch (e) {
        debugPrint('Migration v27: Error clearing last_pull_timestamp: $e');
      }
    }

    if (oldVersion < 26) {
      // Fix corrupted boolean values stored as strings 'false' and 'true'
      final tables = await db.query('sqlite_master',
          columns: ['name'], where: 'type = ?', whereArgs: ['table']);
      for (final table in tables) {
        final tableName = table['name'] as String;
        if (tableName.startsWith('sqlite_')) continue;
        try {
          final columns = await getTableColumns(tableName, db);

          if (columns.contains('deleted')) {
            await db.execute(
                "UPDATE $tableName SET deleted = 0 WHERE deleted = 'false'");
            await db.execute(
                "UPDATE $tableName SET deleted = 1 WHERE deleted = 'true'");
          }
          if (columns.contains('synced')) {
            await db.execute(
                "UPDATE $tableName SET synced = 0 WHERE synced = 'false'");
            await db.execute(
                "UPDATE $tableName SET synced = 1 WHERE synced = 'true'");
          }
          if (columns.contains('track_batches')) {
            await db.execute(
                "UPDATE $tableName SET track_batches = 0 WHERE track_batches = 'false'");
            await db.execute(
                "UPDATE $tableName SET track_batches = 1 WHERE track_batches = 'true'");
          }
          if (columns.contains('is_active')) {
            await db.execute(
                "UPDATE $tableName SET is_active = 0 WHERE is_active = 'false'");
            await db.execute(
                "UPDATE $tableName SET is_active = 1 WHERE is_active = 'true'");
          }
        } catch (e) {
          debugPrint('Migration error for table $tableName: $e');
        }
      }

      // Force a full re-sync from cloud.
      // Records may have been silently dropped during previous syncs because
      // boolean values from Firestore caused SQLite insert failures.
      // Clearing last_pull_timestamp ensures the next sync re-downloads everything
      // with the corrected bool→int conversion now in place.
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('last_pull_timestamp');
        debugPrint(
            '✅ Migration v26: Cleared last_pull_timestamp to force full re-sync.');
      } catch (e) {
        debugPrint('Migration v26: Error clearing last_pull_timestamp: $e');
      }
    }

    if (oldVersion < 2) {
      // Add batch tracking support to existing database

      // Add new columns to products table
      await db
          .execute('ALTER TABLE products ADD COLUMN unit TEXT DEFAULT "pcs"');
      await db.execute(
          'ALTER TABLE products ADD COLUMN track_batches INTEGER DEFAULT 0');

      // Rename barcode to base_barcode
      await db.execute(
          'ALTER TABLE products RENAME COLUMN barcode TO base_barcode');

      // Create new batch tables
      await db.execute('''
        CREATE TABLE product_batches (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          product_id INTEGER NOT NULL,
          batch_number TEXT NOT NULL,
          barcode TEXT UNIQUE NOT NULL,
          factory_location TEXT,
          supplier_name TEXT,
          production_date TEXT,
          expiry_date TEXT,
          purchase_date TEXT,
          purchase_price REAL,
          stock INTEGER NOT NULL DEFAULT 0,
          initial_stock INTEGER,
          notes TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE
        )
      ''');

      await db.execute('''
        CREATE TABLE barcode_lookup (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          barcode TEXT UNIQUE NOT NULL,
          product_id INTEGER NOT NULL,
          batch_id INTEGER,
          is_primary INTEGER DEFAULT 0,
          created_at TEXT NOT NULL,
          FOREIGN KEY (product_id) REFERENCES products(id),
          FOREIGN KEY (batch_id) REFERENCES product_batches(id)
        )
      ''');

      await db.execute('''
        CREATE TABLE batch_stock_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          batch_id INTEGER NOT NULL,
          product_id INTEGER NOT NULL,
          quantity_change INTEGER NOT NULL,
          type TEXT NOT NULL,
          reference_id INTEGER,
          notes TEXT,
          created_at TEXT NOT NULL,
          FOREIGN KEY (batch_id) REFERENCES product_batches(id),
          FOREIGN KEY (product_id) REFERENCES products(id)
        )
      ''');

      // Add batch columns to sale_items
      await db.execute('ALTER TABLE sale_items ADD COLUMN batch_id INTEGER');
      await db.execute('ALTER TABLE sale_items ADD COLUMN batch_number TEXT');

      // Migrate existing barcodes to barcode_lookup table
      final products = await db.query('products',
          where: 'base_barcode IS NOT NULL AND base_barcode != ""');
      for (var product in products) {
        await _insertWithId(db, 'barcode_lookup', {
          'barcode': product['base_barcode'],
          'product_id': product['id'],
          'batch_id': null,
          'is_primary': 1,
          'created_at': DateTime.now().toIso8601String(),
        });
      }

      // Create new indexes
      await db.execute(
          'CREATE INDEX idx_products_track_batches ON products(track_batches)');
      await db.execute(
          'CREATE INDEX idx_product_batches_product_id ON product_batches(product_id)');
      await db.execute(
          'CREATE INDEX idx_product_batches_barcode ON product_batches(barcode)');
      await db.execute(
          'CREATE INDEX idx_product_batches_expiry ON product_batches(expiry_date)');
      await db.execute(
          'CREATE INDEX idx_barcode_lookup_barcode ON barcode_lookup(barcode)');
      await db.execute(
          'CREATE INDEX idx_barcode_lookup_product_id ON barcode_lookup(product_id)');
      await db.execute(
          'CREATE INDEX idx_sale_items_batch_id ON sale_items(batch_id)');
      await db.execute(
          'CREATE INDEX idx_batch_stock_history_batch_id ON batch_stock_history(batch_id)');
    }

    if (oldVersion < 3) {
      // Add customer management support

      // Create customers table
      await db.execute('''
        CREATE TABLE customers (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          phone TEXT,
          address TEXT,
          total_debt REAL DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )
      ''');

      // Create customer payments table
      await db.execute('''
        CREATE TABLE customer_payments (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          customer_id INTEGER NOT NULL,
          amount REAL NOT NULL,
          payment_date TEXT NOT NULL,
          note TEXT,
          synced INTEGER DEFAULT 0,
          FOREIGN KEY (customer_id) REFERENCES customers(id) ON DELETE CASCADE
        )
      ''');

      // Add customer_id to sales table
      await db.execute('ALTER TABLE sales ADD COLUMN customer_id INTEGER');

      // Create indexes for customer tables
      await db.execute('CREATE INDEX idx_customers_name ON customers(name)');
      await db.execute('CREATE INDEX idx_customers_phone ON customers(phone)');
      await db.execute(
          'CREATE INDEX idx_customer_payments_customer_id ON customer_payments(customer_id)');
      await db
          .execute('CREATE INDEX idx_sales_customer_id ON sales(customer_id)');
    }

    if (oldVersion < 4) {
      await db.execute('''
        CREATE TABLE suppliers (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          phone TEXT,
          address TEXT,
          category TEXT,
          notes TEXT,
          provided_items TEXT,
          total_pending REAL DEFAULT 0.0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )''');

      await db.execute('''
        CREATE TABLE purchases (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          supplier_id INTEGER REFERENCES suppliers(id),
          total_amount REAL NOT NULL,
          date TEXT NOT NULL,
          status TEXT NOT NULL,
          notes TEXT,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )''');

      await db.execute('''
        CREATE TABLE purchase_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          purchase_id INTEGER REFERENCES purchases(id),
          product_id INTEGER REFERENCES products(id),
          product_name TEXT NOT NULL,
          quantity REAL NOT NULL,
          cost_price REAL NOT NULL,
          batch_number TEXT,
          expiry_date TEXT
        )''');

      await db.execute('CREATE INDEX idx_suppliers_name ON suppliers(name)');
      await db.execute(
          'CREATE INDEX idx_purchases_supplier_id ON purchases(supplier_id)');
      await db.execute(
          'CREATE INDEX idx_purchase_items_purchase_id ON purchase_items(purchase_id)');
    }

    if (oldVersion < 5) {
      // Add cost_price to sale_items for historical profit tracking
      await db.execute(
          'ALTER TABLE sale_items ADD COLUMN cost_price REAL DEFAULT 0.0');
    }

    if (oldVersion < 6) {
      // Create employees table
      await db.execute('''
        CREATE TABLE employees (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          pin TEXT NOT NULL,
          role TEXT NOT NULL DEFAULT 'cashier',
          is_active INTEGER DEFAULT 1,
          created_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )
      ''');

      // Seed initial admin
      await _insertWithId(db, 'employees', {
        'name': 'Shop Owner',
        'pin': '1234',
        'role': 'admin',
        'is_active': 1,
        'created_at': DateTime.now().toIso8601String(),
      });
    }

    if (oldVersion < 7) {
      // Add employee tracking to sales and stock history
      await db.execute('ALTER TABLE sales ADD COLUMN employee_id INTEGER');
      await db
          .execute('ALTER TABLE stock_history ADD COLUMN employee_id INTEGER');
      await db.execute(
          'ALTER TABLE batch_stock_history ADD COLUMN employee_id INTEGER');

      // Create index for performance
      await db
          .execute('CREATE INDEX idx_sales_employee_id ON sales(employee_id)');
    }

    if (oldVersion < 8) {
      // Phase 24: Bulk & Fractional Inventory Support
      // SQLite handles INTEGER to REAL transition naturally for existing columns.
      // We primarily need the version bump to ensure new installs get the REAL type
      // and app code treats these values as doubles.
      // No explicit ALTER TABLE needed as SQLite dynamic typing allows REAL in INTEGER columns.
      debugPrint(
          '🚀 Migrating to Database v8: Fractional Stock Support enabled.');
    }

    if (oldVersion < 9) {
      // Phase 25: Returns & Refunds
      await db.execute('''
        CREATE TABLE sales_returns (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          sale_id INTEGER NOT NULL,
          return_date TEXT NOT NULL,
          refund_amount REAL NOT NULL,
          refund_type TEXT NOT NULL,
          reason TEXT,
          employee_id INTEGER,
          synced INTEGER DEFAULT 0,
          server_timestamp TEXT,
          FOREIGN KEY (sale_id) REFERENCES sales(id)
        )
      ''');

      await db.execute('''
        CREATE TABLE sales_return_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          return_id INTEGER NOT NULL,
          product_id INTEGER NOT NULL,
          batch_id INTEGER,
          quantity REAL NOT NULL,
          refund_amount REAL NOT NULL,
          condition TEXT NOT NULL,
          FOREIGN KEY (return_id) REFERENCES sales_returns(id) ON DELETE CASCADE,
          FOREIGN KEY (product_id) REFERENCES products(id),
          FOREIGN KEY (batch_id) REFERENCES product_batches(id)
        )
      ''');

      await db.execute(
          'CREATE INDEX idx_sales_returns_sale_id ON sales_returns(sale_id)');
      await db.execute(
          'CREATE INDEX idx_sales_return_items_return_id ON sales_return_items(return_id)');

      debugPrint(
          '🚀 Migrating to Database v9: Returns & Refunds tables created.');
    }

    if (oldVersion < 11) {
      // Fix missing columns that were accidentally omitted from onCreate or previous milestones
      try {
        await db.execute(
            'ALTER TABLE sale_items ADD COLUMN discount REAL DEFAULT 0.0');
      } catch (e) {
        debugPrint('⚠️ sale_items.discount already exists: $e');
      }

      try {
        await db.execute(
            'ALTER TABLE batch_stock_history ADD COLUMN employee_id INTEGER');
      } catch (e) {
        debugPrint('⚠️ batch_stock_history.employee_id already exists: $e');
      }

      debugPrint('🚀 Migrating to Database v11: Schema corrections applied.');
    }

    if (oldVersion < 12) {
      // Phase 1: Multi-User System

      // Add permissions and updated_at to employees
      try {
        await db.execute('ALTER TABLE employees ADD COLUMN permissions TEXT');
        await db.execute('ALTER TABLE employees ADD COLUMN updated_at TEXT');
        await db.execute(
            "ALTER TABLE employees ADD COLUMN status TEXT DEFAULT 'active'");
      } catch (e) {
        debugPrint('⚠️ Error altering employees table: $e');
      }

      // Migrate is_active to status
      try {
        await db.rawUpdate(
            "UPDATE employees SET status = 'active' WHERE is_active = 1");
        await db.rawUpdate(
            "UPDATE employees SET status = 'inactive' WHERE is_active = 0");
      } catch (e) {
        debugPrint('⚠️ Error migrating is_active: $e');
      }

      // Create employee_shifts table
      await db.execute('''
        CREATE TABLE employee_shifts (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          employee_id INTEGER NOT NULL,
          clock_in TEXT NOT NULL,
          clock_out TEXT,
          sales_count INTEGER DEFAULT 0,
          sales_total REAL DEFAULT 0,
          cash_collected REAL DEFAULT 0,
          created_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          FOREIGN KEY (employee_id) REFERENCES employees(id)
        )
      ''');

      // Update existing admin role to 'owner' if needed
      try {
        await db.rawUpdate(
            "UPDATE employees SET role = 'owner' WHERE role = 'admin'");
      } catch (e) {
        debugPrint('⚠️ Error updating roles: $e');
      }

      debugPrint(
          '🚀 Migrating to Database v12: Multi-User System tables created.');
    }

    if (oldVersion < 13) {
      // Phase: Multi-Branch System

      // 1. Create branches table
      await db.execute('''
        CREATE TABLE branches (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          address TEXT,
          phone TEXT,
          business_type TEXT,
          is_active INTEGER DEFAULT 1,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )
      ''');

      // 2. Seed default branch
      final String timestamp = DateTime.now().toIso8601String();
      await _insertWithId(db, 'branches', {
        'id': 1,
        'name': 'Main Branch',
        'is_active': 1,
        'created_at': timestamp,
        'updated_at': timestamp,
      });

      // 3. Add branch_id to all relevant tables
      final tablesToUpdate = [
        'products',
        'employees',
        'sales',
        'purchases',
        'expenses',
        'customers',
        'suppliers',
        'product_batches',
        'stock_history',
        'batch_stock_history',
        'sales_returns'
      ];

      for (var table in tablesToUpdate) {
        try {
          await db.execute(
              'ALTER TABLE $table ADD COLUMN branch_id INTEGER NOT NULL DEFAULT 1');
        } catch (e) {
          debugPrint('⚠️ Error adding branch_id to $table: $e');
        }
      }

      debugPrint(
          '🚀 Migrating to Database v13: Multi-Branch System implemented.');
    }

    if (oldVersion < 14) {
      try {
        await db
            .execute('ALTER TABLE employees ADD COLUMN last_device_id TEXT');
        debugPrint(
            '🚀 Migrating to Database v14: Staff Multi-Device support added.');
      } catch (e) {
        debugPrint('⚠️ Migration error (v14): $e');
      }
    }

    if (oldVersion < 15) {
      try {
        await db.execute('''
          CREATE TABLE discounts (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            branch_id INTEGER NOT NULL DEFAULT 1,
            product_id INTEGER,
            category TEXT,
            discount_value REAL NOT NULL,
            discount_type TEXT NOT NULL,
            start_date TEXT NOT NULL,
            end_date TEXT NOT NULL,
            is_clearance INTEGER DEFAULT 0,
            is_active INTEGER DEFAULT 1,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            synced INTEGER DEFAULT 0,
            deleted INTEGER DEFAULT 0,
            FOREIGN KEY (branch_id) REFERENCES branches(id),
            FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE
          )
        ''');
        await db.execute(
            'CREATE INDEX idx_discounts_product_id ON discounts(product_id)');
        await db.execute(
            'CREATE INDEX idx_discounts_dates ON discounts(start_date, end_date)');
        debugPrint('🚀 Migrating to Database v15: Discounts table created.');
      } catch (e) {
        debugPrint('⚠️ Migration error (v15): $e');
      }
    }

    if (oldVersion < 16) {
      try {
        // Check if table exists before creating
        final tables = await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='discounts'");
        if (tables.isEmpty) {
          await db.execute('''
            CREATE TABLE discounts (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              branch_id INTEGER NOT NULL DEFAULT 1,
              product_id INTEGER,
              category TEXT,
              discount_value REAL NOT NULL,
              discount_type TEXT NOT NULL,
              start_date TEXT NOT NULL,
              end_date TEXT NOT NULL,
              is_clearance INTEGER DEFAULT 0,
              is_active INTEGER DEFAULT 1,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              synced INTEGER DEFAULT 0,
              deleted INTEGER DEFAULT 0,
              FOREIGN KEY (branch_id) REFERENCES branches(id),
              FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE
            )
          ''');
          await db.execute(
              'CREATE INDEX idx_discounts_product_id ON discounts(product_id)');
          await db.execute(
              'CREATE INDEX idx_discounts_dates ON discounts(start_date, end_date)');
          debugPrint('🚀 Migrating to Database v16: Discounts table created.');
        } else {
          debugPrint('✅ Database v16: Discounts table already exists.');
        }
      } catch (e) {
        debugPrint('⚠️ Migration error (v16): $e');
      }
    }
    if (oldVersion < 19) {
      try {
        await db.execute('ALTER TABLE sales ADD COLUMN server_timestamp TEXT');
      } catch (e) {
        debugPrint('⚠️ sales.server_timestamp already exists: $e');
      }
      debugPrint(
          '🚀 Migrating to Database v19: Added server_timestamp to sales table.');
    }
    if (oldVersion < 20) {
      try {
        await db.execute(
            'ALTER TABLE sales ADD COLUMN service_charge REAL DEFAULT 0.0');
      } catch (e) {
        debugPrint('⚠️ sales.service_charge may already exist: $e');
      }

      // Package Items table
      await db.execute('''
        CREATE TABLE IF NOT EXISTS package_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          package_id INTEGER NOT NULL,
          component_id INTEGER NOT NULL,
          quantity REAL NOT NULL DEFAULT 1.0,
          created_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          FOREIGN KEY (package_id) REFERENCES products(id) ON DELETE CASCADE,
          FOREIGN KEY (component_id) REFERENCES products(id) ON DELETE CASCADE
        )
      ''');
      await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_package_items_package_id ON package_items(package_id)');

      debugPrint(
          '🚀 Migrating to Database v20: Added service_charge, and package_items table.');
    }

    if (oldVersion < 21) {
      try {
        await db.execute(
            'ALTER TABLE products ADD COLUMN supplier_id INTEGER REFERENCES suppliers(id)');
      } catch (e) {
        debugPrint('⚠️ products.supplier_id may already exist: $e');
      }
      debugPrint(
          '🚀 Migrating to Database v21: Added supplier_id to products table.');
    }

    if (oldVersion < 22) {
      try {
        await db.execute(
            'ALTER TABLE sales_returns ADD COLUMN server_timestamp TEXT');
      } catch (e) {
        debugPrint('⚠️ sales_returns.server_timestamp may already exist: $e');
      }
      debugPrint(
          '🚀 Migrating to Database v22: Added server_timestamp to sales_returns table.');
    }

    if (oldVersion < 23) {
      try {
        await db.execute('ALTER TABLE suppliers ADD COLUMN notes TEXT');
      } catch (e) {
        debugPrint('⚠️ suppliers.notes may already exist: $e');
      }
      debugPrint(
          '🚀 Migrating to Database v23: Added notes to suppliers table.');
    }

    if (oldVersion < 24) {
      try {
        await db
            .execute('ALTER TABLE suppliers ADD COLUMN provided_items TEXT');
      } catch (e) {
        debugPrint('⚠️ suppliers.provided_items may already exist: $e');
      }
      debugPrint(
          '🚀 Migrating to Database v24: Added provided_items to suppliers table.');
    }

    if (oldVersion < 25) {
      debugPrint('🚀 Migrating to Database v25: Multi-Vertical Architecture');

      // 1. ALTER existing tables
      try {
        await db
            .execute('ALTER TABLE branches ADD COLUMN operating_hours TEXT');
      } catch (e) {}
      try {
        await db.execute('ALTER TABLE sales ADD COLUMN appointment_id INTEGER');
      } catch (e) {}
      try {
        await db
            .execute('ALTER TABLE sales ADD COLUMN custom_order_id INTEGER');
      } catch (e) {}
      try {
        await db.execute('ALTER TABLE sales ADD COLUMN cashier_name TEXT');
      } catch (e) {}
      try {
        await db.execute(
            'ALTER TABLE sale_items ADD COLUMN item_type TEXT DEFAULT "product"');
      } catch (e) {}
      try {
        await db
            .execute('ALTER TABLE sale_items ADD COLUMN service_id INTEGER');
      } catch (e) {}
      try {
        await db
            .execute('ALTER TABLE employees ADD COLUMN skill_service_ids TEXT');
      } catch (e) {}

      // 2. CREATE new tables
      await db.execute('''
        CREATE TABLE IF NOT EXISTS services (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          branch_id INTEGER NOT NULL DEFAULT 1,
          name TEXT NOT NULL,
          category TEXT,
          price REAL NOT NULL,
          duration_minutes INTEGER DEFAULT 30,
          requires_booking INTEGER DEFAULT 1,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (branch_id) REFERENCES branches(id)
        )
      ''');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS appointments (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          branch_id INTEGER NOT NULL DEFAULT 1,
          customer_id INTEGER,
          employee_id INTEGER,
          service_ids TEXT NOT NULL,
          scheduled_start TEXT NOT NULL,
          scheduled_end TEXT NOT NULL,
          status TEXT DEFAULT 'booked',
          notes TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (branch_id) REFERENCES branches(id),
          FOREIGN KEY (customer_id) REFERENCES customers(id),
          FOREIGN KEY (employee_id) REFERENCES employees(id)
        )
      ''');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS staff_availability (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          employee_id INTEGER NOT NULL,
          day_of_week INTEGER NOT NULL,
          start_time TEXT,
          end_time TEXT,
          is_off_day INTEGER DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (employee_id) REFERENCES employees(id) ON DELETE CASCADE
        )
      ''');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS custom_orders (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          branch_id INTEGER NOT NULL DEFAULT 1,
          customer_id INTEGER,
          due_date TEXT NOT NULL,
          deposit_amount REAL DEFAULT 0,
          deposit_paid INTEGER DEFAULT 0,
          total_amount REAL NOT NULL,
          status TEXT DEFAULT 'placed',
          notes TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (branch_id) REFERENCES branches(id),
          FOREIGN KEY (customer_id) REFERENCES customers(id)
        )
      ''');

      await db.execute('''
        CREATE TABLE IF NOT EXISTS custom_order_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          order_id INTEGER NOT NULL,
          description TEXT NOT NULL,
          quantity REAL NOT NULL,
          unit_price REAL NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (order_id) REFERENCES custom_orders(id) ON DELETE CASCADE
        )
      ''');
    }
    StartupLogger.log(
        'DatabaseService: Schema migration to v$newVersion completed successfully');
  }

  // ==================== BRANCH OPERATIONS ====================

  Future<int> insertBranch(Branch branch) async {
    final db = await database;
    return await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'branches', branch.toMap());
      await _addToSyncQueue('branches', id, 'INSERT', executor: txn);
      return id;
    });
  }

  /// Copies all active products from [fromBranchId] into [toBranchId].
  /// When [copyStock] is false (default), each copied product starts with 0 stock
  /// so the new branch tracks its own stock levels independently.
  Future<int> copyProductsToBranch({
    required int fromBranchId,
    required int toBranchId,
    bool copyStock = false,
  }) async {
    if (fromBranchId == toBranchId) return 0;
    final db = await database;
    final now = DateTime.now().toIso8601String();
    int count = 0;

    await db.transaction((txn) async {
      final sourceProducts = await txn.query(
        'products',
        where: 'branch_id = ? AND deleted = 0',
        whereArgs: [fromBranchId],
      );
      for (final src in sourceProducts) {
        final copy = Map<String, dynamic>.from(src);
        copy.remove('id');
        copy['branch_id'] = toBranchId;
        if (!copyStock) {
          copy['stock'] = 0.0;
        }
        copy['created_at'] = now;
        copy['updated_at'] = now;
        copy['synced'] = 0;
        copy['deleted'] = 0;
        final newId = await _insertWithId(txn, 'products', copy);
        await _addToSyncQueue('products', newId, 'INSERT', executor: txn);
        count++;
      }
    });
    return count;
  }

  /// Transfers [quantity] of a product from [fromBranchId] to [toBranchId].
  /// Automatically finds or creates the matching product in [toBranchId]
  /// (by `base_barcode` first, then `name`) and logs `stock_history` entries
  /// for both branches.
  Future<void> transferStockBetweenBranches({
    required int fromBranchId,
    required int toBranchId,
    required int sourceProductId,
    required double quantity,
    String? notes,
  }) async {
    if (fromBranchId == toBranchId || quantity <= 0) {
      throw ArgumentError('Invalid branch transfer parameters');
    }
    final db = await database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      final srcRows = await txn.query(
        'products',
        where: 'id = ? AND branch_id = ? AND deleted = 0',
        whereArgs: [sourceProductId, fromBranchId],
        limit: 1,
      );
      if (srcRows.isEmpty) {
        throw StateError('Source product not found in source branch');
      }
      final src = srcRows.first;
      final currentSrcStock = (src['stock'] as num?)?.toDouble() ?? 0.0;
      if (currentSrcStock < quantity) {
        throw StateError('Insufficient stock (${currentSrcStock.toStringAsFixed(2)} available)');
      }

      // 1. Deduct from source branch
      await txn.update(
        'products',
        {
          'stock': currentSrcStock - quantity,
          'updated_at': now,
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [sourceProductId],
      );
      final outHistId = await _insertWithId(txn, 'stock_history', {
        'branch_id': fromBranchId,
        'product_id': sourceProductId,
        'quantity_change': -quantity,
        'type': 'transfer_out',
        'notes': notes ?? 'Transfer to Branch $toBranchId',
        'created_at': now,
      });
      await _addToSyncQueue('stock_history', outHistId, 'INSERT', executor: txn);
      await _addToSyncQueue('products', sourceProductId, 'UPDATE', executor: txn);

      // 2. Find or create matching product in destination branch
      final barcode = (src['base_barcode'] as String?)?.trim();
      List<Map<String, dynamic>> destRows = const [];
      if (barcode != null && barcode.isNotEmpty) {
        destRows = await txn.query(
          'products',
          where: 'branch_id = ? AND base_barcode = ? AND deleted = 0',
          whereArgs: [toBranchId, barcode],
          limit: 1,
        );
      }
      if (destRows.isEmpty) {
        destRows = await txn.query(
          'products',
          where: 'branch_id = ? AND name = ? AND deleted = 0',
          whereArgs: [toBranchId, src['name']],
          limit: 1,
        );
      }

      int destProductId;
      if (destRows.isNotEmpty) {
        destProductId = destRows.first['id'] as int;
        final curDestStock = (destRows.first['stock'] as num?)?.toDouble() ?? 0.0;
        await txn.update(
          'products',
          {
            'stock': curDestStock + quantity,
            'updated_at': now,
            'synced': 0,
          },
          where: 'id = ?',
          whereArgs: [destProductId],
        );
        await _addToSyncQueue('products', destProductId, 'UPDATE', executor: txn);
      } else {
        final copy = Map<String, dynamic>.from(src);
        copy.remove('id');
        copy['branch_id'] = toBranchId;
        copy['stock'] = quantity;
        copy['created_at'] = now;
        copy['updated_at'] = now;
        copy['synced'] = 0;
        copy['deleted'] = 0;
        destProductId = await _insertWithId(txn, 'products', copy);
        await _addToSyncQueue('products', destProductId, 'INSERT', executor: txn);
      }

      final inHistId = await _insertWithId(txn, 'stock_history', {
        'branch_id': toBranchId,
        'product_id': destProductId,
        'quantity_change': quantity,
        'type': 'transfer_in',
        'notes': notes ?? 'Transfer from Branch $fromBranchId',
        'created_at': now,
      });
      await _addToSyncQueue('stock_history', inHistId, 'INSERT', executor: txn);
    });
  }

  Future<List<Branch>> getAllBranches() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'branches',
      where: 'deleted = 0',
      orderBy: 'id ASC', // Main branch (id:1) first
    );
    return List.generate(maps.length, (i) => Branch.fromMap(maps[i]));
  }

  Future<int> deleteBranch(int id) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'branches',
        {'deleted': 1, 'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [id],
      );
      await _addToSyncQueue('branches', id, 'DELETE', executor: txn);
      return count;
    });
  }

  Future<Branch?> getBranch(int id) async {
    final db = await database;
    final maps = await db.query('branches', where: 'id = ?', whereArgs: [id]);
    if (maps.isEmpty) return null;
    return Branch.fromMap(maps.first);
  }

  Future<int> updateBranch(Branch branch) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'branches',
        branch.toMap(),
        where: 'id = ?',
        whereArgs: [branch.id],
      );
      if (branch.id != null) {
        await _addToSyncQueue('branches', branch.id!, 'UPDATE', executor: txn);
      }
      return count;
    });
  }

  // ==================== SERVICE OPERATIONS ====================

  Future<int> insertService(Service service) async {
    final db = await database;
    return await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'services', service.toMap());
      await _addToSyncQueue('services', id, 'INSERT', executor: txn);
      return id;
    });
  }

  Future<int> updateService(Service service) async {
    final db = await database;
    return await db.transaction((txn) async {
      final data = service.toMap();
      data['updated_at'] = DateTime.now().toIso8601String();
      data['synced'] = 0; // Mark for sync

      final count = await txn.update(
        'services',
        data,
        where: 'id = ?',
        whereArgs: [service.id],
      );
      if (service.id != null) {
        await _addToSyncQueue('services', service.id!, 'UPDATE', executor: txn);
      }
      return count;
    });
  }

  Future<int> deleteService(int id) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'services',
        {
          'deleted': 1,
          'synced': 0,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await _addToSyncQueue('services', id, 'UPDATE', executor: txn);
      return count;
    });
  }

  Future<List<Service>> getAllServices(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'services',
      where: 'branch_id = ? AND deleted = 0',
      whereArgs: [branchId],
      orderBy: 'name ASC',
    );
    return List.generate(maps.length, (i) => Service.fromMap(maps[i]));
  }

  Future<List<Service>> searchServices(String query, int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'services',
      where:
          'branch_id = ? AND deleted = 0 AND (name LIKE ? OR category LIKE ?)',
      whereArgs: [branchId, '%$query%', '%$query%'],
      orderBy: 'name ASC',
    );
    return List.generate(maps.length, (i) => Service.fromMap(maps[i]));
  }

  Future<Service?> getServiceById(int id) async {
    final db = await database;
    final maps = await db.query(
      'services',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isNotEmpty) {
      return Service.fromMap(maps.first);
    }
    return null;
  }

  // ==================== PRODUCT OPERATIONS ====================

  Future<int> insertProduct(Product product) async {
    if (product.stock < 0) {
      throw ArgumentError('Product stock cannot be negative');
    }
    final db = await database;
    final tokens = SinhalaSearchService.generateSearchTokens(
      name: product.name,
      nameSinhala: product.nameSinhala,
      nameEnglish: product.nameEnglish,
      searchAliases: product.searchAliases,
      baseBarcode: product.baseBarcode,
    );
    final productToSave = product.copyWith(normalizedTerms: tokens.join(','));

    return await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'products', productToSave.toMap());

      if (productToSave.baseBarcode != null) {
        await _safeSetBarcodeLookup(txn, productToSave.baseBarcode!, id, null);
      }

      // Log Initial Stock History if > 0
      if (productToSave.stock > 0) {
        final historyId = await _insertWithId(txn, 'stock_history', {
          'branch_id': productToSave.branchId,
          'product_id': id,
          'quantity_change': productToSave.stock,
          'type': 'adjustment',
          'notes': 'Initial Stock',
          'created_at': DateTime.now().toIso8601String(),
        });
        await _addToSyncQueue('stock_history', historyId, 'INSERT',
            executor: txn);
      }

      await _addToSyncQueue('products', id, 'INSERT', executor: txn);
      return id;
    });
  }

  Future<int> insertProductsBatch(List<Product> products) async {
    final db = await database;
    int count = 0;
    const int batchSize = 50;

    for (var i = 0; i < products.length; i += batchSize) {
      final end =
          (i + batchSize < products.length) ? i + batchSize : products.length;
      final batchProducts = products.sublist(i, end);

      await db.transaction((txn) async {
        for (var product in batchProducts) {
          final tokens = SinhalaSearchService.generateSearchTokens(
            name: product.name,
            nameSinhala: product.nameSinhala,
            nameEnglish: product.nameEnglish,
            searchAliases: product.searchAliases,
            baseBarcode: product.baseBarcode,
          );
          final productToSave = product.normalizedTerms != null
              ? product
              : product.copyWith(normalizedTerms: tokens.join(','));

          final id =
              await _insertWithId(txn, 'products', productToSave.toMap());

          if (productToSave.baseBarcode != null) {
            await _safeSetBarcodeLookup(
                txn, productToSave.baseBarcode!, id, null);
          }

          if (productToSave.stock > 0) {
            final historyId = await _insertWithId(txn, 'stock_history', {
              'branch_id': productToSave.branchId,
              'product_id': id,
              'quantity_change': productToSave.stock,
              'type': 'adjustment',
              'notes': 'Initial Stock',
              'created_at': DateTime.now().toIso8601String(),
            });
            await _addToSyncQueue('stock_history', historyId, 'INSERT',
                executor: txn);
          }

          await _addToSyncQueue('products', id, 'INSERT', executor: txn);
          count++;
        }
      });
      // Yield between batches to allow UI threads and other queries to execute, preventing ANRs
      await Future.delayed(const Duration(milliseconds: 10));
    }
    return count;
  }

  Future<List<Product>> getAllProducts(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT p.*, COALESCE(b.total_stock, 0.0) AS total_stock
      FROM products p
      LEFT JOIN (
        SELECT product_id, SUM(stock) AS total_stock
        FROM product_batches
        WHERE deleted = 0
        GROUP BY product_id
      ) b ON b.product_id = p.id
      WHERE p.branch_id = ? AND p.deleted = 0
      ORDER BY p.name ASC
    ''', [branchId]);
    return List.generate(maps.length, (i) => Product.fromMap(maps[i]));
  }

  Future<Product?> getProductById(int id) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT p.*, 
             COALESCE((SELECT SUM(b.stock) FROM product_batches b WHERE b.product_id = p.id AND b.deleted = 0), 0.0) AS total_stock
      FROM products p
      WHERE p.id = ? AND p.deleted = 0
      LIMIT 1
    ''', [id]);
    if (maps.isEmpty) return null;
    return Product.fromMap(maps.first);
  }

  Future<Product?> getProductByBarcode(String barcode, int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT p.*, 
             COALESCE((SELECT SUM(b.stock) FROM product_batches b WHERE b.product_id = p.id AND b.deleted = 0), 0.0) AS total_stock
      FROM products p
      WHERE p.base_barcode = ? AND p.branch_id = ? AND p.deleted = 0
      LIMIT 1
    ''', [barcode, branchId]);
    if (maps.isEmpty) return null;
    return Product.fromMap(maps.first);
  }

  Future<List<Product>> searchProducts(String query, int branchId) async {
    final clean = query.trim();
    if (clean.isEmpty) {
      return await getAllProducts(branchId);
    }
    final allProducts = await getAllProducts(branchId);
    return SinhalaSearchService.filterAndRank(allProducts, clean);
  }

  Future<List<Product>> getLowStockProducts(int branchId,
      [int? threshold]) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT p.*, 
             COALESCE((SELECT SUM(b.stock) FROM product_batches b WHERE b.product_id = p.id AND b.deleted = 0), 0.0) AS total_stock
      FROM products p 
      WHERE p.branch_id = ? AND p.deleted = 0 AND 
            (CASE WHEN p.track_batches = 1 
                  THEN COALESCE((SELECT SUM(b.stock) FROM product_batches b WHERE b.product_id = p.id AND b.deleted = 0), 0.0) 
                  ELSE p.stock 
             END) < ?
      ORDER BY (CASE WHEN p.track_batches = 1 
                     THEN COALESCE((SELECT SUM(b.stock) FROM product_batches b WHERE b.product_id = p.id AND b.deleted = 0), 0.0) 
                     ELSE p.stock 
                END) ASC
      LIMIT 70
    ''', [branchId, threshold ?? 10]);

    return List.generate(maps.length, (i) => Product.fromMap(maps[i]));
  }

  Future<int> updateProduct(Product product) async {
    if (product.stock < 0) {
      throw ArgumentError('Product stock cannot be negative');
    }
    final db = await database;
    final tokens = SinhalaSearchService.generateSearchTokens(
      name: product.name,
      nameSinhala: product.nameSinhala,
      nameEnglish: product.nameEnglish,
      searchAliases: product.searchAliases,
      baseBarcode: product.baseBarcode,
    );
    final productToSave = product.copyWith(normalizedTerms: tokens.join(','));

    return await db.transaction((txn) async {
      // Check if price or cost or unit changed to log in price_history
      if (productToSave.id != null) {
        final existing = await txn.query(
          'products',
          columns: ['price', 'cost_price', 'unit'],
          where: 'id = ?',
          whereArgs: [productToSave.id],
        );
        if (existing.isNotEmpty) {
          final oldPrice = (existing.first['price'] as num?)?.toDouble() ?? 0.0;
          final oldCost = (existing.first['cost_price'] as num?)?.toDouble();
          final oldUnit = existing.first['unit'] as String?;

          if (oldPrice != productToSave.price ||
              oldCost != productToSave.costPrice ||
              oldUnit != productToSave.unit) {
            final historyId = await _insertWithId(txn, 'price_history', {
              'product_id': productToSave.id,
              'branch_id': productToSave.branchId,
              'old_price': oldPrice,
              'new_price': productToSave.price,
              'old_cost_price': oldCost,
              'new_cost_price': productToSave.costPrice,
              'old_unit': oldUnit,
              'new_unit': productToSave.unit,
              'reason': 'Product price/cost adjustment',
              'changed_by': 'Admin',
              'created_at': DateTime.now().toIso8601String(),
            });
            await _addToSyncQueue('price_history', historyId, 'INSERT',
                executor: txn);
          }
        }
      }

      final productMap = _sanitizeData(productToSave.toMap());
      final cols = await getTableColumns('products', txn);
      if (cols.isNotEmpty) {
        productMap.removeWhere((key, value) => !cols.contains(key));
      }
      final count = await txn.update(
        'products',
        productMap,
        where: 'id = ?',
        whereArgs: [productToSave.id],
      );

      // Update barcode lookup if barcode changed
      if (product.id != null && product.baseBarcode != null) {
        // Delete old primary lookup
        await txn.delete(
          'barcode_lookup',
          where: 'product_id = ? AND is_primary = ?',
          whereArgs: [product.id, 1],
        );

        // Safely set the new primary lookup
        await _safeSetBarcodeLookup(
            txn, product.baseBarcode!, product.id!, null);
      }

      if (product.id != null) {
        await _addToSyncQueue('products', product.id!, 'UPDATE', executor: txn);
      }
      return count;
    });
  }

  Future<int> updateProductStock(int productId, double newStock) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'products',
        {
          'stock': newStock,
          'updated_at': DateTime.now().toIso8601String(),
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [productId],
      );
      await _addToSyncQueue('products', productId, 'UPDATE', executor: txn);
      return count;
    });
  }

  Future<int> deleteProduct(int id) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'products',
        {
          'deleted': 1,
          'updated_at': DateTime.now().toIso8601String(),
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );

      // Delete all barcode lookups for this product
      await txn.delete(
        'barcode_lookup',
        where: 'product_id = ?',
        whereArgs: [id],
      );

      // Soft-delete all batches of this product
      await txn.update(
        'product_batches',
        {
          'deleted': 1,
          'synced': 0,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'product_id = ?',
        whereArgs: [id],
      );

      await _addToSyncQueue('products', id, 'DELETE', executor: txn);
      return count;
    });
  }

  /// Fast single-transaction bulk soft-archive for hundreds/thousands of products
  /// (runs in <50ms instead of N separate transactions & N UI rebuilds).
  Future<int> bulkArchiveProducts(List<int> ids) async {
    if (ids.isEmpty) return 0;
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();
    int totalUpdated = 0;

    await db.transaction((txn) async {
      const int chunkSize = 400;
      for (int i = 0; i < ids.length; i += chunkSize) {
        final chunk = ids.sublist(
          i,
          (i + chunkSize) > ids.length ? ids.length : (i + chunkSize),
        );
        final placeholders = List.filled(chunk.length, '?').join(',');

        final count = await txn.rawUpdate(
          'UPDATE products SET deleted = 1, updated_at = ?, synced = 0 WHERE id IN ($placeholders)',
          [nowIso, ...chunk],
        );
        totalUpdated += count;

        await txn.rawDelete(
          'DELETE FROM barcode_lookup WHERE product_id IN ($placeholders)',
          chunk,
        );

        await txn.rawUpdate(
          'UPDATE product_batches SET deleted = 1, synced = 0, updated_at = ? WHERE product_id IN ($placeholders)',
          [nowIso, ...chunk],
        );

        for (final id in chunk) {
          await _addToSyncQueue('products', id, 'DELETE', executor: txn);
        }
      }
    });

    return totalUpdated;
  }

  /// Retrieves price change history for a specific product.
  Future<List<PriceHistory>> getPriceHistory(int productId) async {
    final db = await database;
    final results = await db.query(
      'price_history',
      where: 'product_id = ? AND deleted = 0',
      whereArgs: [productId],
      orderBy: 'created_at DESC',
    );
    return results.map((m) => PriceHistory.fromMap(m)).toList();
  }

  /// Retrieves recent price changes across the branch.
  Future<List<PriceHistory>> getAllPriceHistory(
      {int branchId = 1, int limit = 100}) async {
    final db = await database;
    final results = await db.query(
      'price_history',
      where: 'branch_id = ? AND deleted = 0',
      whereArgs: [branchId],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return results.map((m) => PriceHistory.fromMap(m)).toList();
  }

  /// Returns all archived (soft-deleted) products for a branch.
  Future<List<Product>> getArchivedProducts(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'products',
      where: 'branch_id = ? AND deleted = 1',
      whereArgs: [branchId],
      orderBy: 'updated_at DESC',
    );
    return List.generate(maps.length, (i) => Product.fromMap(maps[i]));
  }

  /// Restores an archived product by setting deleted = 0.
  Future<int> restoreProduct(int id) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'products',
        {
          'deleted': 0,
          'updated_at': DateTime.now().toIso8601String(),
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await _addToSyncQueue('products', id, 'UPDATE', executor: txn);
      return count;
    });
  }

  // ==================== SALE OPERATIONS ====================

  /// Atomically reverts a just-completed sale so the cashier can go back
  /// from the post-sale print/receipt screen to edit items or payment without
  /// leaving duplicate sales or corrupted stock/credit balances.
  Future<bool> revertSaleForEdit(int saleId) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();

    return await db.transaction((txn) async {
      final salesRows = await txn.query(
        'sales',
        where: 'id = ? AND deleted = 0',
        whereArgs: [saleId],
        limit: 1,
      );
      if (salesRows.isEmpty) return false;

      final saleRow = salesRows.first;
      final branchId = (saleRow['branch_id'] as int?) ?? 1;
      final paymentMethod = (saleRow['payment_method'] as String?) ?? 'cash';
      final customerId = saleRow['customer_id'] as int?;
      final saleTotal = (saleRow['total'] as num?)?.toDouble() ?? 0.0;

      // 1. Soft-delete the sale
      await txn.update(
        'sales',
        {'deleted': 1, 'synced': 0},
        where: 'id = ?',
        whereArgs: [saleId],
      );
      await _addToSyncQueue('sales', saleId, 'DELETE', executor: txn);

      // 2. Revert customer credit debt if sale was on credit
      if (paymentMethod == 'credit' && customerId != null && saleTotal > 0) {
        await txn.rawUpdate('''
          UPDATE customers
          SET total_debt = CASE WHEN total_debt >= ? THEN total_debt - ? ELSE 0 END,
              updated_at = ?,
              synced = 0
          WHERE id = ?
        ''', [saleTotal, saleTotal, nowIso, customerId]);
        await _addToSyncQueue('customers', customerId, 'UPDATE', executor: txn);
      }

      // 3. Restore batch & product stock from sale_items
      final items = await txn.query(
        'sale_items',
        where: 'sale_id = ?',
        whereArgs: [saleId],
      );

      for (final item in items) {
        final productId = (item['product_id'] as int?) ?? 0;
        final itemType = (item['item_type'] as String?) ?? 'product';
        if (productId == 0 || productId == 999999999 || itemType == 'service') {
          continue;
        }
        final qty = (item['quantity'] as num?)?.toDouble() ?? 0.0;
        if (qty <= 0) continue;

        final batchId = item['batch_id'] as int?;
        if (batchId != null) {
          await txn.rawUpdate(
            'UPDATE product_batches SET stock = stock + ?, updated_at = ?, synced = 0 WHERE id = ?',
            [qty, nowIso, batchId],
          );
          await _addToSyncQueue('product_batches', batchId, 'UPDATE',
              executor: txn);
          final bhId = await _insertWithId(txn, 'batch_stock_history', {
            'branch_id': branchId,
            'batch_id': batchId,
            'product_id': productId,
            'quantity_change': qty,
            'type': 'edit_revert',
            'reference_id': saleId,
            'notes': 'Reverted Sale #$saleId for editing',
            'created_at': nowIso,
          });
          await _addToSyncQueue('batch_stock_history', bhId, 'INSERT',
              executor: txn);
        } else {
          final prodRows = await txn.query(
            'products',
            columns: ['type', 'track_batches'],
            where: 'id = ?',
            whereArgs: [productId],
            limit: 1,
          );
          if (prodRows.isNotEmpty) {
            final pType = (prodRows.first['type'] as String?) ?? 'product';
            if (pType == 'product') {
              await txn.rawUpdate(
                'UPDATE products SET stock = stock + ?, updated_at = ?, synced = 0 WHERE id = ?',
                [qty, nowIso, productId],
              );
              await _addToSyncQueue('products', productId, 'UPDATE',
                  executor: txn);
              final shId = await _insertWithId(txn, 'stock_history', {
                'branch_id': branchId,
                'product_id': productId,
                'quantity_change': qty,
                'type': 'edit_revert',
                'reference_id': saleId,
                'notes': 'Reverted Sale #$saleId for editing',
                'created_at': nowIso,
              });
              await _addToSyncQueue('stock_history', shId, 'INSERT',
                  executor: txn);
            }
          }
        }
      }

      return true;
    });
  }

  Future<int> insertSale(
    Sale sale,
    List<CartItem> cartItems, {
    bool allowNegativeStock = false,
  }) async {
    final db = await database;

    // Use transaction for atomic operation
    return await db.transaction((txn) async {
      // Insert sale
      final saleId = await _insertWithId(txn, 'sales', sale.toMap());
      await _addToSyncQueue('sales', saleId, 'INSERT', executor: txn);

      // If sale is on credit and has a customer, update customer debt
      if (sale.paymentMethod == 'credit' && sale.customerId != null) {
        await txn.rawUpdate('''
          UPDATE customers 
          SET total_debt = total_debt + ?, updated_at = ?, synced = 0
          WHERE id = ?
        ''', [sale.total, DateTime.now().toIso8601String(), sale.customerId]);
        await _addToSyncQueue('customers', sale.customerId!, 'UPDATE',
            executor: txn);
      }
      // Precompute line tax breakdown for accurate historical record
      final taxInputs = cartItems
          .map((item) => TaxInputItem(
                productId: item.product?.id,
                name: item.itemName,
                quantity: item.pricingQuantity,
                unitPrice: item.itemPrice,
                itemDiscount: item.discount,
                taxStatus: item.taxStatus,
                customTaxRate: item.customTaxRate,
              ))
          .toList();

      final taxBreakdown = TaxCalculator.calculate(
        items: taxInputs,
        isVatEnabled: sale.isVatEnabled,
        defaultVatRate: sale.vatRate,
        pricingType: sale.pricingType,
        billDiscount: sale.discount,
      );

      // Insert sale items
      for (int i = 0; i < cartItems.length; i++) {
        final cartItem = cartItems[i];
        final itemTax =
            (i < taxBreakdown.items.length) ? taxBreakdown.items[i] : null;
        final lineTaxStatus = itemTax?.taxStatus ?? cartItem.taxStatus;
        final lineTaxRate = itemTax?.taxRate ?? 0.0;
        final lineTaxAmount = itemTax?.taxAmount ?? 0.0;
        final lineTaxableAmount = itemTax?.taxableAmount ?? 0.0;

        // Skip inventory logic for quick items and services
        if (cartItem.isQuickItem || cartItem.itemType == 'service') {
          // Ensure a dummy product with ID 999999999 exists so the SQLite FOREIGN KEY constraint isn't violated
          await txn.execute('''
            INSERT OR IGNORE INTO products 
            (id, branch_id, name, price, created_at, updated_at, deleted, synced) 
            VALUES 
            (999999999, 1, 'System Service Placeholder', 0, '${DateTime.now().toIso8601String()}', '${DateTime.now().toIso8601String()}', 1, 1)
          ''');

          // Just insert the sale item record
          final saleItem = SaleItem(
            saleId: saleId,
            productId:
                999999999, // Quick items/services don't have a standard product ID
            itemType: cartItem.itemType,
            serviceId: cartItem.serviceId,
            productName: cartItem.itemName,
            quantity: cartItem.quantity,
            unitPrice: cartItem.itemPrice,
            total: cartItem.total,
            costPrice: 0.0, // No cost price for quick items/services
            discount: cartItem.discount,
            taxStatus: lineTaxStatus,
            taxRate: lineTaxRate,
            taxAmount: lineTaxAmount,
            taxableAmount: lineTaxableAmount,
          );
          await _insertWithId(txn, 'sale_items', saleItem.toMap());
          continue; // Skip inventory updates
        }

        // Check if product tracks batches
        // We need to fetch product info inside transaction to be safe?
        // Or rely on passing trackBatches via CartItem/Product?
        // Let's query the product's track_batches status
        final productParams = await txn.query('products',
            columns: ['track_batches', 'stock', 'cost_price', 'type'],
            where: 'id = ?',
            whereArgs: [cartItem.product!.id]);

        if (productParams.isEmpty) {
          // Product not found in products table (e.g. ad-hoc item or removed product).
          // Fall back gracefully using placeholder product 999999999 so foreign key constraints are not violated.
          await txn.execute('''
            INSERT OR IGNORE INTO products 
            (id, branch_id, name, price, created_at, updated_at, deleted, synced) 
            VALUES 
            (999999999, 1, 'System Service Placeholder', 0, '${DateTime.now().toIso8601String()}', '${DateTime.now().toIso8601String()}', 1, 1)
          ''');

          final saleItem = SaleItem(
            saleId: saleId,
            productId: 999999999,
            itemType: cartItem.itemType,
            productName: cartItem.itemName,
            quantity: cartItem.quantity,
            unitPrice: cartItem.itemPrice,
            total: cartItem.total,
            costPrice: cartItem.product?.costPrice ?? 0.0,
            discount: cartItem.discount,
            taxStatus: lineTaxStatus,
            taxRate: lineTaxRate,
            taxAmount: lineTaxAmount,
            taxableAmount: lineTaxableAmount,
          );
          await _insertWithId(txn, 'sale_items', saleItem.toMap());
          continue;
        }

        final trackBatches =
            (productParams.first['track_batches'] as int?) == 1;
        final double fallbackCost =
            (productParams.first['cost_price'] as num?)?.toDouble() ?? 0.0;
        final String productType =
            (productParams.first['type'] as String?) ?? 'product';

        if (productType == 'service') {
          final saleItem = SaleItem(
            saleId: saleId,
            productId: cartItem.product!.id!,
            productName: cartItem.product!.name,
            quantity: cartItem.quantity,
            unitPrice: cartItem.product!.price,
            total: cartItem.total,
            costPrice: fallbackCost,
            discount: cartItem.discount,
            taxStatus: lineTaxStatus,
            taxRate: lineTaxRate,
            taxAmount: lineTaxAmount,
            taxableAmount: lineTaxableAmount,
          );
          await _insertWithId(txn, 'sale_items', saleItem.toMap());
          continue; // Skip stock updates completely for services
        }

        if (productType == 'package') {
          final saleItem = SaleItem(
            saleId: saleId,
            productId: cartItem.product!.id!,
            productName: cartItem.product!.name,
            quantity: cartItem.quantity,
            unitPrice: cartItem.product!.price,
            total: cartItem.total,
            costPrice: fallbackCost,
            discount: cartItem.discount,
            taxStatus: lineTaxStatus,
            taxRate: lineTaxRate,
            taxAmount: lineTaxAmount,
            taxableAmount: lineTaxableAmount,
          );
          await _insertWithId(txn, 'sale_items', saleItem.toMap());

          // Deplete stock for physical components of the package
          final components = await txn.query('package_items',
              where: 'package_id = ?', whereArgs: [cartItem.product!.id]);
          for (var comp in components) {
            final compId = comp['component_id'] as int;
            final qtyMultiplier = (comp['quantity'] as num).toDouble();
            final totalComponentQtyToDeplete =
                qtyMultiplier * cartItem.quantity;

            final compParams = await txn.query('products',
                columns: ['track_batches', 'type'],
                where: 'id = ?',
                whereArgs: [compId]);
            if (compParams.isEmpty) continue;

            final compType = (compParams.first['type'] as String?) ?? 'product';
            if (compType == 'service') continue;

            final compTrackBatches =
                (compParams.first['track_batches'] as int) == 1;

            if (compTrackBatches) {
              final nowComp = DateTime.now();
              final todayMidnightComp =
                  DateTime(nowComp.year, nowComp.month, nowComp.day)
                      .toIso8601String();
              final batches = await txn.query(
                'product_batches',
                where:
                    'product_id = ? AND deleted = ? AND stock > ? AND (expiry_date IS NULL OR expiry_date >= ?)',
                whereArgs: [compId, 0, 0, todayMidnightComp],
                orderBy: 'expiry_date ASC',
              );

              double remainingToSell = totalComponentQtyToDeplete;
              for (var batch in batches) {
                if (remainingToSell <= 0) break;
                final batchStock = (batch['stock'] as num?)?.toDouble() ?? 0.0;
                final batchId = batch['id'] as int;
                final takeFromBatch =
                    remainingToSell > batchStock ? batchStock : remainingToSell;

                await txn.rawUpdate('''
                  UPDATE product_batches SET stock = stock - ?, updated_at = ?, synced = 0 WHERE id = ?
                ''',
                    [takeFromBatch, DateTime.now().toIso8601String(), batchId]);
                await _addToSyncQueue('product_batches', batchId, 'UPDATE',
                    executor: txn);

                final batchHistoryId =
                    await _insertWithId(txn, 'batch_stock_history', {
                  'branch_id': sale.branchId,
                  'batch_id': batchId,
                  'product_id': compId,
                  'quantity_change': -takeFromBatch,
                  'type': 'sale_package_component',
                  'reference_id': saleId,
                  'employee_id': sale.employeeId,
                  'created_at': DateTime.now().toIso8601String(),
                });
                await _addToSyncQueue(
                    'batch_stock_history', batchHistoryId, 'INSERT',
                    executor: txn);
                remainingToSell -= takeFromBatch;
              }
            }

            // Deduct total component stock from products table (allow negative only when enabled by shop owner)
            final updatedCompRows = allowNegativeStock
                ? await txn.rawUpdate('''
                    UPDATE products
                    SET stock = stock - ?, updated_at = ?, synced = 0
                    WHERE id = ?
                  ''', [
                    totalComponentQtyToDeplete,
                    DateTime.now().toIso8601String(),
                    compId,
                  ])
                : await txn.rawUpdate('''
                    UPDATE products
                    SET stock = stock - ?, updated_at = ?, synced = 0
                    WHERE id = ? AND stock >= ?
                  ''', [
                    totalComponentQtyToDeplete,
                    DateTime.now().toIso8601String(),
                    compId,
                    totalComponentQtyToDeplete - 0.0001,
                  ]);
            if (updatedCompRows == 0) {
              throw Exception(
                  'Insufficient stock for package component #$compId.');
            }
            await _addToSyncQueue('products', compId, 'UPDATE', executor: txn);

            final historyId = await _insertWithId(txn, 'stock_history', {
              'branch_id': sale.branchId,
              'product_id': compId,
              'quantity_change': -totalComponentQtyToDeplete,
              'type': 'sale_package_component',
              'reference_id': saleId,
              'employee_id': sale.employeeId,
              'created_at': DateTime.now().toIso8601String(),
            });
            await _addToSyncQueue('stock_history', historyId, 'INSERT',
                executor: txn);
          }
          continue; // Done with package
        }

        if (trackBatches) {
          // BATCH TRACKING LOGIC (strictly in baseQuantity)
          final double requiredBaseQty = cartItem.baseQuantity;
          final nowDirect = DateTime.now();
          final todayMidnightDirect =
              DateTime(nowDirect.year, nowDirect.month, nowDirect.day);

          if (cartItem.batchId != null) {
            // Case 1: Specific batch selected
            final batchData = await txn.query('product_batches',
                columns: [
                  'id',
                  'product_id',
                  'purchase_price',
                  'selling_price',
                  'stock',
                  'expiry_date',
                  'deleted'
                ],
                where: 'id = ?',
                whereArgs: [cartItem.batchId],
                limit: 1);
            if (batchData.isEmpty ||
                (batchData.first['deleted'] as int? ?? 0) == 1 ||
                batchData.first['product_id'] != cartItem.product!.id) {
              throw Exception(
                  'Selected batch ${cartItem.batchNumber ?? cartItem.batchId} is invalid or deleted.');
            }
            final expStr = batchData.first['expiry_date'] as String?;
            if (expStr != null) {
              final exp = DateTime.tryParse(expStr);
              if (exp != null &&
                  DateTime(exp.year, exp.month, exp.day)
                      .isBefore(todayMidnightDirect)) {
                throw Exception(
                    'Selected batch ${cartItem.batchNumber ?? cartItem.batchId} is expired.');
              }
            }
            final double currentBatchStock =
                (batchData.first['stock'] as num?)?.toDouble() ?? 0.0;
            if (!allowNegativeStock &&
                currentBatchStock + 0.0001 < requiredBaseQty) {
              throw Exception(
                  'Insufficient stock in batch ${cartItem.batchNumber ?? cartItem.batchId}.');
            }

            final double batchCost =
                (batchData.first['purchase_price'] as num?)?.toDouble() ??
                    fallbackCost;
            final double unitPrice = cartItem.itemPrice;

            final saleItem = SaleItem(
              saleId: saleId,
              productId: cartItem.product!.id!,
              productName: cartItem.product!.name,
              quantity: requiredBaseQty,
              unitPrice: unitPrice,
              total: cartItem.total,
              costPrice: batchCost,
              batchId: cartItem.batchId,
              batchNumber: cartItem.batchNumber,
              discount: cartItem.discount,
              soldUnit: cartItem.itemUnit,
              soldQuantity: cartItem.quantity,
              sellingMode: cartItem.sellingMode,
              packSize: cartItem.packSize,
              taxStatus: lineTaxStatus,
              taxRate: lineTaxRate,
              taxAmount: lineTaxAmount,
              taxableAmount: lineTaxableAmount,
            );
            await _insertWithId(txn, 'sale_items', saleItem.toMap());

            // Atomic conditional stock deduction
            final updatedRows = allowNegativeStock
                ? await txn.rawUpdate('''
                    UPDATE product_batches
                    SET stock = stock - ?, updated_at = ?, synced = 0
                    WHERE id = ? AND deleted = 0
                  ''', [
                    requiredBaseQty,
                    DateTime.now().toIso8601String(),
                    cartItem.batchId,
                  ])
                : await txn.rawUpdate('''
                    UPDATE product_batches 
                    SET stock = stock - ?, updated_at = ?, synced = 0
                    WHERE id = ? AND deleted = 0 AND stock >= ?
                  ''', [
                    requiredBaseQty,
                    DateTime.now().toIso8601String(),
                    cartItem.batchId,
                    requiredBaseQty - 0.0001
                  ]);
            if (updatedRows == 0) {
              throw Exception(
                  'Concurrent stock conflict for batch ${cartItem.batchNumber ?? cartItem.batchId}.');
            }
            await _addToSyncQueue(
                'product_batches', cartItem.batchId!, 'UPDATE',
                executor: txn);

            // Log batch history
            final batchHistoryId =
                await _insertWithId(txn, 'batch_stock_history', {
              'branch_id': sale.branchId,
              'batch_id': cartItem.batchId,
              'product_id': cartItem.product!.id,
              'quantity_change': -requiredBaseQty,
              'type': 'sale',
              'reference_id': saleId,
              'employee_id': sale.employeeId,
              'created_at': DateTime.now().toIso8601String(),
            });
            await _addToSyncQueue(
                'batch_stock_history', batchHistoryId, 'INSERT',
                executor: txn);
          } else {
            // Case 2: No batch selected, use FEFO (NULL expiry last)
            final batches = await txn.query(
              'product_batches',
              where:
                  'product_id = ? AND deleted = ? AND stock > ? AND (expiry_date IS NULL OR expiry_date >= ?)',
              whereArgs: [
                cartItem.product!.id,
                0,
                0,
                todayMidnightDirect.toIso8601String()
              ],
              orderBy:
                  'CASE WHEN expiry_date IS NULL THEN 1 ELSE 0 END ASC, expiry_date ASC, created_at ASC',
            );

            double remainingToSell = requiredBaseQty;

            for (var batch in batches) {
              if (remainingToSell <= 0.0001) break;

              final batchStock = (batch['stock'] as num?)?.toDouble() ?? 0.0;
              final batchId = batch['id'] as int;
              final batchNumber = batch['batch_number'] as String;
              final double batchCost =
                  (batch['purchase_price'] as num?)?.toDouble() ?? fallbackCost;
              final double batchSellingPrice =
                  (batch['selling_price'] as num?)?.toDouble() ??
                      cartItem.itemPrice;

              final takeFromBatch =
                  remainingToSell > batchStock ? batchStock : remainingToSell;
              final fraction =
                  requiredBaseQty > 0 ? (takeFromBatch / requiredBaseQty) : 1.0;
              final splitTaxAmount =
                  TaxCalculator.round2(lineTaxAmount * fraction);
              final splitTaxableAmount =
                  TaxCalculator.round2(lineTaxableAmount * fraction);

              final isPackMode = cartItem.sellingMode == 'pack';
              final double lineUnitPrice =
                  isPackMode ? cartItem.itemPrice : batchSellingPrice;
              final double lineTotal = isPackMode
                  ? TaxCalculator.round2(cartItem.total * fraction)
                  : (batchSellingPrice * takeFromBatch) -
                      (fraction * cartItem.discount);

              final saleItem = SaleItem(
                saleId: saleId,
                productId: cartItem.product!.id!,
                productName: cartItem.product!.name,
                quantity: takeFromBatch,
                unitPrice: lineUnitPrice,
                total: lineTotal,
                costPrice: batchCost,
                batchId: batchId,
                batchNumber: batchNumber,
                discount: fraction * cartItem.discount,
                soldUnit: cartItem.itemUnit,
                soldQuantity: cartItem.quantity * fraction,
                sellingMode: cartItem.sellingMode,
                packSize: cartItem.packSize,
                taxStatus: lineTaxStatus,
                taxRate: lineTaxRate,
                taxAmount: splitTaxAmount,
                taxableAmount: splitTaxableAmount,
              );
              await _insertWithId(txn, 'sale_items', saleItem.toMap());

              final updatedRows = await txn.rawUpdate('''
                UPDATE product_batches 
                SET stock = stock - ?, updated_at = ?, synced = 0
                WHERE id = ? AND deleted = 0 AND stock >= ?
              ''', [
                takeFromBatch,
                DateTime.now().toIso8601String(),
                batchId,
                takeFromBatch - 0.0001
              ]);
              if (updatedRows == 0) {
                throw Exception(
                    'Concurrent stock conflict for batch $batchNumber.');
              }
              await _addToSyncQueue('product_batches', batchId, 'UPDATE',
                  executor: txn);

              final batchHistoryId =
                  await _insertWithId(txn, 'batch_stock_history', {
                'branch_id': sale.branchId,
                'batch_id': batchId,
                'product_id': cartItem.product!.id,
                'quantity_change': -takeFromBatch,
                'type': 'sale',
                'reference_id': saleId,
                'employee_id': sale.employeeId,
                'created_at': DateTime.now().toIso8601String(),
              });
              await _addToSyncQueue(
                  'batch_stock_history', batchHistoryId, 'INSERT',
                  executor: txn);

              remainingToSell -= takeFromBatch;
            }

            if (remainingToSell > 0.0001) {
              if (!allowNegativeStock) {
                throw Exception(
                    'Insufficient batch stock for ${cartItem.product!.name}.');
              }
              final fraction = requiredBaseQty > 0
                  ? (remainingToSell / requiredBaseQty)
                  : 1.0;
              final fallbackSaleItem = SaleItem(
                saleId: saleId,
                productId: cartItem.product!.id!,
                productName: cartItem.product!.name,
                quantity: remainingToSell,
                unitPrice: cartItem.itemPrice,
                total: TaxCalculator.round2(cartItem.total * fraction),
                costPrice: fallbackCost,
                discount: fraction * cartItem.discount,
                soldUnit: cartItem.itemUnit,
                soldQuantity: cartItem.quantity * fraction,
                sellingMode: cartItem.sellingMode,
                packSize: cartItem.packSize,
                taxStatus: lineTaxStatus,
                taxRate: lineTaxRate,
                taxAmount: TaxCalculator.round2(lineTaxAmount * fraction),
                taxableAmount:
                    TaxCalculator.round2(lineTaxableAmount * fraction),
              );
              await _insertWithId(txn, 'sale_items', fallbackSaleItem.toMap());
            }
          }
        } else {
          // NO BATCH TRACKING (Standard behavior)
          final saleItem = SaleItem(
            saleId: saleId,
            productId: cartItem.product!.id!,
            productName: cartItem.product!.name,
            quantity: cartItem.baseQuantity,
            unitPrice: cartItem.itemPrice,
            total: cartItem.total,
            costPrice: fallbackCost,
            discount: cartItem.discount,
            soldUnit: cartItem.itemUnit,
            soldQuantity: cartItem.quantity,
            sellingMode: cartItem.sellingMode,
            packSize: cartItem.packSize,
            taxStatus: lineTaxStatus,
            taxRate: lineTaxRate,
            taxAmount: lineTaxAmount,
            taxableAmount: lineTaxableAmount,
          );
          await _insertWithId(txn, 'sale_items', saleItem.toMap());
        }

        // Update product total stock (never allow negative stock for physical products)
        final nowIso = DateTime.now().toIso8601String();
        if (cartItem.product!.trackBatches) {
          await txn.rawUpdate('''
            UPDATE products
            SET stock = COALESCE((
              SELECT SUM(stock) FROM product_batches WHERE product_id = ? AND deleted = 0
            ), 0.0),
            updated_at = ?,
            synced = 0
            WHERE id = ?
          ''', [cartItem.product!.id, nowIso, cartItem.product!.id]);
        } else if (cartItem.product!.type == 'product') {
          final updatedProdRows = allowNegativeStock
              ? await txn.rawUpdate('''
                  UPDATE products 
                  SET stock = stock - ?, updated_at = ?, synced = 0
                  WHERE id = ?
                ''', [
                  cartItem.baseQuantity,
                  nowIso,
                  cartItem.product!.id,
                ])
              : await txn.rawUpdate('''
                  UPDATE products 
                  SET stock = stock - ?, updated_at = ?, synced = 0
                  WHERE id = ? AND stock >= ?
                ''', [
                  cartItem.baseQuantity,
                  nowIso,
                  cartItem.product!.id,
                  cartItem.baseQuantity - 0.0001,
                ]);
          if (updatedProdRows == 0) {
            throw Exception(
                'Insufficient stock for ${cartItem.product!.name}. Stock cannot go negative.');
          }
        }
        await _addToSyncQueue('products', cartItem.product!.id!, 'UPDATE',
            executor: txn);

        // Add stock history (common)
        final historyId = await _insertWithId(txn, 'stock_history', {
          'branch_id': sale.branchId,
          'product_id': cartItem.product!.id,
          'quantity_change': -cartItem.baseQuantity,
          'type': 'sale',
          'reference_id': saleId,
          'employee_id': sale.employeeId,
          'created_at': DateTime.now().toIso8601String(),
        });
        await _addToSyncQueue('stock_history', historyId, 'INSERT',
            executor: txn);
      }

      return saleId;
    });
  }

  Future<List<Sale>> getAllSales(
    int branchId, {
    int? limit,
    bool includeItems = true,
  }) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'sales',
      where: '(branch_id = ? OR ? = 0) AND deleted = ?',
      whereArgs: [branchId, branchId, 0],
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return await _attachItemsToSales(maps, includeItems: includeItems);
  }

  Future<List<Sale>> _attachItemsToSales(
    List<Map<String, dynamic>> maps, {
    bool includeItems = true,
  }) async {
    if (maps.isEmpty) return [];

    final db = await database;
    final sales = List.generate(maps.length, (i) => Sale.fromMap(maps[i]));
    final saleIds = sales.map((s) => s.id).whereType<int>().toList();

    if (saleIds.isEmpty) return sales;

    // Fetch employee names (cashiers) for these sales in safe chunks (<999 bind vars)
    final employeeIds =
        sales.map((s) => s.employeeId).whereType<int>().toSet().toList();
    final Map<int, String> employeeNames = {};
    if (employeeIds.isNotEmpty) {
      const chunkSize = 500;
      for (var i = 0; i < employeeIds.length; i += chunkSize) {
        final chunk = employeeIds.sublist(
          i,
          i + chunkSize > employeeIds.length ? employeeIds.length : i + chunkSize,
        );
        final empPlaceholders = List.filled(chunk.length, '?').join(',');
        final empMaps = await db.query(
          'employees',
          columns: ['id', 'name'],
          where: 'id IN ($empPlaceholders)',
          whereArgs: chunk,
        );
        for (var emp in empMaps) {
          employeeNames[emp['id'] as int] = emp['name'] as String;
        }
      }
    }

    if (!includeItems) {
      return sales
          .map((s) => s.copyWith(
                cashierName: employeeNames[s.employeeId],
              ))
          .toList();
    }

    // Fetch items in safe chunks of 500 so IN (...) never exceeds SQLite's 999 bind-variable limit
    final Map<int, List<SaleItem>> itemsBySaleId = {};
    const chunkSize = 500;
    for (var i = 0; i < saleIds.length; i += chunkSize) {
      final chunk = saleIds.sublist(
        i,
        i + chunkSize > saleIds.length ? saleIds.length : i + chunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final itemMaps = await db.query(
        'sale_items',
        where: 'sale_id IN ($placeholders)',
        whereArgs: chunk,
      );
      for (var map in itemMaps) {
        final item = SaleItem.fromMap(map);
        itemsBySaleId.putIfAbsent(item.saleId, () => []).add(item);
      }
    }

    // Attach items and cashier to sales
    return sales
        .map((s) => s.copyWith(
              items: itemsBySaleId[s.id] ?? [],
              cashierName: employeeNames[s.employeeId],
            ))
        .toList();
  }

  Future<Sale?> getSaleById(int id) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'sales',
      where: 'id = ? AND deleted = ?',
      whereArgs: [id, 0],
      limit: 1,
    );
    if (maps.isEmpty) return null;

    final sales = await _attachItemsToSales(maps);
    return sales.isNotEmpty ? sales.first : null;
  }

  Future<List<Sale>> getSalesToday(int branchId) async {
    final db = await database;
    final today = DateTime.now();
    final startOfDay =
        DateTime(today.year, today.month, today.day).toIso8601String();

    final List<Map<String, dynamic>> maps = await db.query(
      'sales',
      where: '(branch_id = ? OR ? = 0) AND deleted = ? AND created_at >= ?',
      whereArgs: [branchId, branchId, 0, startOfDay],
      orderBy: 'created_at DESC',
    );
    return await _attachItemsToSales(maps);
  }

  Future<List<Sale>> getSalesByRange(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'sales',
      where:
          '(branch_id = ? OR ? = 0) AND deleted = ? AND created_at BETWEEN ? AND ?',
      whereArgs: [
        branchId,
        branchId,
        0,
        start.toIso8601String(),
        end.toIso8601String()
      ],
      orderBy: 'created_at DESC',
    );
    return await _attachItemsToSales(maps);
  }

  /// Retrieves comprehensive Sri Lanka VAT reporting data aggregated from completed sales.
  Future<Map<String, dynamic>> getVatReport({
    DateTime? startDate,
    DateTime? endDate,
    int branchId = 1,
  }) async {
    final db = await database;
    final List<dynamic> whereArgs = [];
    final List<String> whereClauses = ['deleted = 0'];

    if (branchId > 0) {
      whereClauses.add('branch_id = ?');
      whereArgs.add(branchId);
    }
    if (startDate != null) {
      whereClauses.add('created_at >= ?');
      whereArgs.add(startDate.toIso8601String());
    }
    if (endDate != null) {
      whereClauses.add('created_at <= ?');
      whereArgs.add(endDate.toIso8601String());
    }

    final whereString = whereClauses.join(' AND ');

    // 1. Overall Aggregates from sales table
    final salesSummary = await db.rawQuery('''
      SELECT 
        COUNT(*) as total_invoices,
        COALESCE(SUM(total), 0) as total_gross_sales,
        COALESCE(SUM(discount), 0) as total_discount,
        COALESCE(SUM(tax), 0) as total_vat_collected,
        COALESCE(SUM(taxable_amount), 0) as total_taxable_sales,
        COALESCE(SUM(tax_exempt_amount), 0) as total_exempt_sales,
        COALESCE(SUM(tax_zero_rated_amount), 0) as total_zero_rated_sales
      FROM sales
      WHERE $whereString
    ''', whereArgs);

    // 2. Sales by VAT Rate (from sale_items joined with sales)
    final itemsWhereArgs = List.from(whereArgs);
    final itemsWhereString = whereClauses.map((c) => 's.$c').join(' AND ');
    final salesByRate = await db.rawQuery('''
      SELECT 
        si.tax_rate,
        si.tax_status,
        COUNT(si.id) as item_count,
        COALESCE(SUM(si.quantity), 0) as total_quantity,
        COALESCE(SUM(si.taxable_amount), 0) as taxable_amount,
        COALESCE(SUM(si.tax_amount), 0) as vat_amount,
        COALESCE(SUM(si.total), 0) as total_amount
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE $itemsWhereString
      GROUP BY si.tax_status, si.tax_rate
      ORDER BY si.tax_rate DESC
    ''', itemsWhereArgs);

    // 3. Daily Summary
    final dailySummary = await db.rawQuery('''
      SELECT 
        strftime('%Y-%m-%d', created_at) as sale_date,
        COUNT(*) as invoice_count,
        COALESCE(SUM(taxable_amount), 0) as taxable_sales,
        COALESCE(SUM(tax_exempt_amount), 0) as exempt_sales,
        COALESCE(SUM(tax_zero_rated_amount), 0) as zero_rated_sales,
        COALESCE(SUM(tax), 0) as vat_collected,
        COALESCE(SUM(total), 0) as total_sales
      FROM sales
      WHERE $whereString
      GROUP BY strftime('%Y-%m-%d', created_at)
      ORDER BY sale_date DESC
    ''', whereArgs);

    // 4. Monthly Summary
    final monthlySummary = await db.rawQuery('''
      SELECT 
        strftime('%Y-%m', created_at) as sale_month,
        COUNT(*) as invoice_count,
        COALESCE(SUM(taxable_amount), 0) as taxable_sales,
        COALESCE(SUM(tax_exempt_amount), 0) as exempt_sales,
        COALESCE(SUM(tax_zero_rated_amount), 0) as zero_rated_sales,
        COALESCE(SUM(tax), 0) as vat_collected,
        COALESCE(SUM(total), 0) as total_sales
      FROM sales
      WHERE $whereString
      GROUP BY strftime('%Y-%m', created_at)
      ORDER BY sale_month DESC
    ''', whereArgs);

    // 5. Invoices with Tax Information
    final invoices = await db.rawQuery('''
      SELECT 
        id, bill_number, created_at, customer_name, customer_phone, customer_tin, customer_vat_number,
        invoice_type, pricing_type, vat_rate, is_vat_enabled,
        taxable_amount, tax_exempt_amount, tax_zero_rated_amount, tax, discount, total
      FROM sales
      WHERE $whereString
      ORDER BY created_at DESC
      LIMIT 100
    ''', whereArgs);

    return {
      'summary': salesSummary.isNotEmpty ? salesSummary.first : {},
      'sales_by_rate': salesByRate,
      'daily_summary': dailySummary,
      'monthly_summary': monthlySummary,
      'invoices': invoices,
    };
  }

  Future<Map<String, dynamic>> getTodayStats(int branchId) async {
    final db = await database;
    final today = DateTime.now();
    final startOfDay =
        DateTime(today.year, today.month, today.day).toIso8601String();

    // 1. Get raw sales and bill-level discounts
    final salesResult = await db.rawQuery('''
      SELECT 
        COUNT(*) as bill_count,
        COALESCE(SUM(total), 0) as total_sales,
        COALESCE(SUM(discount), 0) as bill_discounts,
        COALESCE(AVG(total), 0) as avg_bill
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at >= ?
    ''', [branchId, branchId, startOfDay]);

    // 2. Get item-level discounts
    final itemDiscountsResult = await db.rawQuery('''
      SELECT COALESCE(SUM(si.discount), 0) as item_discounts
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at >= ?
    ''', [branchId, branchId, startOfDay]);

    // 3. Get today's refunds (amount + count)
    final refundsResult = await db.rawQuery('''
      SELECT
        COALESCE(SUM(refund_amount), 0) as total_refunds,
        COUNT(*) as refund_count
      FROM sales_returns
      WHERE (branch_id = ? OR ? = 0) AND return_date >= ?
    ''', [branchId, branchId, startOfDay]);

    // 3b. Payment method breakdown (Cash / Card / Credit) for owner drawer monitoring
    final paymentBreakdownResult = await db.rawQuery('''
      SELECT
        LOWER(COALESCE(payment_method, 'cash')) as method,
        COALESCE(SUM(total), 0) as amount
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at >= ?
      GROUP BY LOWER(COALESCE(payment_method, 'cash'))
    ''', [branchId, branchId, startOfDay]);

    // 3c. Today's voided/deleted sales count
    int voidedCount = 0;
    try {
      final voidedResult = await db.rawQuery('''
        SELECT COUNT(*) as voided_count
        FROM sales
        WHERE (branch_id = ? OR ? = 0) AND deleted = 1 AND created_at >= ?
      ''', [branchId, branchId, startOfDay]);
      voidedCount = (voidedResult.first['voided_count'] as num?)?.toInt() ?? 0;
    } catch (_) {
      voidedCount = 0;
    }

    // 3d. Today's expenses total
    double todayExpenses = 0.0;
    try {
      final expResult = await db.rawQuery('''
        SELECT COALESCE(SUM(amount), 0) as total_expenses
        FROM expenses
        WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND date >= ?
      ''', [branchId, branchId, startOfDay]);
      todayExpenses =
          (expResult.first['total_expenses'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    // 4. Get COGS (Cost of Goods Sold) for today's sales
    final cogsResult = await db.rawQuery('''
      SELECT COALESCE(SUM(COALESCE(si.cost_price, 0) * si.quantity), 0) as cogs
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at >= ?
    ''', [branchId, branchId, startOfDay]);

    // 5. Restockable returns cogs to offset
    final restockableCostResult = await db.rawQuery('''
      SELECT COALESCE(SUM(COALESCE(p.cost_price, 0) * sri.quantity), 0) as restock_cogs
      FROM sales_return_items sri
      JOIN products p ON sri.product_id = p.id
      JOIN sales_returns sr ON sri.return_id = sr.id
      WHERE (sr.branch_id = ? OR ? = 0) AND sr.return_date >= ?
        AND sri.condition = 'restockable'
    ''', [branchId, branchId, startOfDay]);

    final salesData = Map<String, dynamic>.from(salesResult.first);
    final double rawSales =
        (salesData['total_sales'] as num?)?.toDouble() ?? 0.0;
    final double billDiscounts =
        (salesData['bill_discounts'] as num?)?.toDouble() ?? 0.0;
    final double itemDiscounts =
        (itemDiscountsResult.first['item_discounts'] as num?)?.toDouble() ??
            0.0;
    final double refunds =
        (refundsResult.first['total_refunds'] as num?)?.toDouble() ?? 0.0;
    final int refundCount =
        (refundsResult.first['refund_count'] as num?)?.toInt() ?? 0;
    double cashSales = 0.0;
    double cardSales = 0.0;
    double creditSales = 0.0;
    for (final row in paymentBreakdownResult) {
      final method = (row['method'] as String?) ?? 'cash';
      final amt = (row['amount'] as num?)?.toDouble() ?? 0.0;
      if (method.contains('card')) {
        cardSales += amt;
      } else if (method.contains('credit')) {
        creditSales += amt;
      } else {
        cashSales += amt;
      }
    }
    final double expectedDrawerCash =
        (cashSales - refunds).clamp(0.0, double.infinity);
    final int billCount = (salesData['bill_count'] as num?)?.toInt() ?? 0;
    final double rawCogs =
        (cogsResult.first['cogs'] as num?)?.toDouble() ?? 0.0;
    final double restockCogs =
        (restockableCostResult.first['restock_cogs'] as num?)?.toDouble() ??
            0.0;
    final double cogs = (rawCogs - restockCogs).clamp(0.0, double.infinity);

    final double netSales = rawSales - refunds;
    final double totalProfit = netSales - cogs;
    final double avgBill = billCount > 0 ? (netSales / billCount) : 0.0;
    final double totalDiscounts = billDiscounts + itemDiscounts;

    final data = <String, dynamic>{
      'total_sales': netSales,
      'totalSales': netSales,
      'gross_sales': rawSales,
      'grossSales': rawSales,
      'bill_count': billCount,
      'totalOrders': billCount,
      'total_orders': billCount,
      'total_profit': totalProfit,
      'totalProfit': totalProfit,
      'gross_profit': totalProfit,
      'grossProfit': totalProfit,
      'avg_bill': avgBill,
      'averageTicket': avgBill,
      'avgTicket': avgBill,
      'total_discounts': totalDiscounts,
      'totalDiscounts': totalDiscounts,
      'refunds': refunds,
      'refund_count': refundCount,
      'voided_count': voidedCount,
      'cash_sales': cashSales,
      'card_sales': cardSales,
      'credit_sales': creditSales,
      'today_expenses': todayExpenses,
      'expected_drawer_cash': expectedDrawerCash,
      'cogs': cogs,
    };

    return data;
  }

  Future<List<Map<String, dynamic>>> getRefundsByRange(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final result = await db.rawQuery('''
      SELECT 
        sr.id,
        sr.sale_id,
        s.bill_number,
        sr.return_date,
        sr.reason,
        sr.refund_amount,
        sr.refund_type as payment_method,
        s.customer_name,
        s.customer_id
      FROM sales_returns sr
      JOIN sales s ON sr.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND sr.return_date BETWEEN ? AND ?
      ORDER BY sr.return_date DESC
    ''', [branchId, branchId, start.toIso8601String(), end.toIso8601String()]);

    // For each refund, we need its items
    final List<Map<String, dynamic>> refundsWithItems = [];
    for (var row in result) {
      final refund = Map<String, dynamic>.from(row);
      final items = await db.rawQuery('''
        SELECT 
          sri.*,
          p.name as product_name,
          sri.refund_amount as total
        FROM sales_return_items sri
        JOIN products p ON sri.product_id = p.id
        WHERE sri.return_id = ?
      ''', [refund['id']]);
      refund['items'] = items;
      refundsWithItems.add(refund);
    }

    return refundsWithItems;
  }

  /// Get Damage and Waste report aggregating stock write-offs and damaged returns
  Future<List<Map<String, dynamic>>> getDamageAndWasteReport(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;

    // We combine two sources using UNION ALL:
    // 1. Manual stock adjustments (write-offs) where quantity_change < 0
    // 2. Customer returns marked as 'damaged'

    final result = await db.rawQuery('''
      SELECT 
        'write_off' as source,
        sh.created_at as date,
        p.name as product_name,
        ABS(sh.quantity_change) as quantity,
        ABS(sh.quantity_change) * COALESCE(p.cost_price, 0) as cost_value,
        COALESCE(sh.notes, sh.type) as reason
      FROM stock_history sh
      JOIN products p ON sh.product_id = p.id
      WHERE sh.quantity_change < 0
        AND (
          sh.type IN ('wastage_expired', 'wastage_damaged', 'wastage_spoiled')
          OR (
            sh.type = 'adjustment'
            AND (sh.notes NOT LIKE 'Write-off: Returned to Supplier%' OR sh.notes IS NULL)
            AND (sh.notes NOT LIKE '%returned to supplier%' OR sh.notes IS NULL)
          )
        )
        AND (sh.branch_id = ? OR ? = 0)
        AND sh.created_at BETWEEN ? AND ?
        
      UNION ALL
      
      SELECT 
        'return_damaged' as source,
        sr.return_date as date,
        p.name as product_name,
        sri.quantity as quantity,
        sri.quantity * p.cost_price as cost_value,
        'Customer Return (Damaged)' as reason
      FROM sales_return_items sri
      JOIN sales_returns sr ON sri.return_id = sr.id
      JOIN products p ON sri.product_id = p.id
      WHERE sri.condition = 'damaged'
        AND (sr.branch_id = ? OR ? = 0)
        AND sr.return_date BETWEEN ? AND ?
        
      ORDER BY date DESC
    ''', [
      branchId,
      branchId,
      start.toIso8601String(),
      end.toIso8601String(),
      branchId,
      branchId,
      start.toIso8601String(),
      end.toIso8601String(),
    ]);

    return result;
  }

  /// Get Supplier Returns report aggregating stock write-offs specifically for returning to suppliers
  Future<List<Map<String, dynamic>>> getSupplierReturnsReport(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;

    final result = await db.rawQuery('''
      SELECT 
        'return_supplier' as source,
        sh.created_at as date,
        p.name as product_name,
        s.name as supplier_name,
        sh.reference_id as supplier_id,
        ABS(sh.quantity_change) as quantity,
        ABS(sh.quantity_change) * COALESCE(p.cost_price, 0) as cost_value,
        COALESCE(sh.notes, 'Returned to Supplier') as reason
      FROM stock_history sh
      JOIN products p ON sh.product_id = p.id
      LEFT JOIN suppliers s ON sh.reference_id = s.id
      WHERE sh.quantity_change < 0
        AND (
          sh.type IN ('supplier_return', 'wastage_returned to supplier')
          OR (sh.type = 'adjustment' AND (sh.notes LIKE 'Write-off: Returned to Supplier%' OR sh.notes LIKE '%returned to supplier%'))
        )
        AND (sh.branch_id = ? OR ? = 0)
        AND sh.created_at BETWEEN ? AND ?
      ORDER BY date DESC
    ''', [
      branchId,
      branchId,
      start.toIso8601String(),
      end.toIso8601String(),
    ]);

    return result;
  }

  // Generate unique bill number according to formatting requirements:
  // YYMMM_QQQQ_XXXXX
  Future<String> generateBillNumber(String entityCode) async {
    final db = await database;
    final today = DateTime.now();

    // Calculate the start of the current month in local time to restart numbering monthly
    final startOfMonth = DateTime(today.year, today.month, 1).toIso8601String();

    final result = await db.rawQuery('''
      SELECT COUNT(*) as count FROM sales WHERE created_at >= ?
    ''', [startOfMonth]);

    final count = result.first['count'] as int;

    // YY: last two digits of calendar year
    final yearStr = today.year.toString();
    final yy = yearStr.substring(yearStr.length - 2);

    // MMM: first three characters of name of the calendar month in uppercase letters
    const months = [
      'JAN',
      'FEB',
      'MAR',
      'APR',
      'MAY',
      'JUN',
      'JUL',
      'AUG',
      'SEP',
      'OCT',
      'NOV',
      'DEC'
    ];
    final mmm = months[today.month - 1];

    // QQQQ: Entity code (cleaned to ensure no spaces, limit to 15 characters)
    final cleanedEntityCode = entityCode.trim().replaceAll(' ', '');
    final qqqq = cleanedEntityCode.isEmpty
        ? '1'
        : (cleanedEntityCode.length > 15
            ? cleanedEntityCode.substring(0, 15)
            : cleanedEntityCode);

    // XXXXX: Numeric serial number of the invoice (solely numerical characters, no symbols/alphabets, padded to 5 digits minimum)
    final xxxxx = (count + 1).toString().padLeft(5, '0');

    final serial = '$yy${mmm}_${qqqq}_$xxxxx';

    // Limit to 40 characters in length per requirement
    if (serial.length > 40) {
      return serial.substring(0, 40);
    }
    return serial;
  }

  // ==================== CUSTOMER OPERATIONS ====================

  Future<int> insertCustomer(Customer customer) async {
    final db = await database;
    return await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'customers', customer.toMap());
      await _addToSyncQueue('customers', id, 'INSERT', executor: txn);
      return id;
    });
  }

  Future<List<Customer>> getAllCustomers(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'customers',
      where:
          'deleted = 0 AND (branch_id = ? OR branch_id IS NULL OR branch_id = 0 OR ? = 0)',
      whereArgs: [branchId, branchId],
      orderBy: 'name ASC',
    );
    return List.generate(maps.length, (i) => Customer.fromMap(maps[i]));
  }

  Future<Customer?> getCustomerById(int id) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'customers',
      where: 'id = ? AND deleted = ?',
      whereArgs: [id, 0],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return Customer.fromMap(maps.first);
  }

  /// Get aggregated sales analytics for all customers (RFM Data)
  Future<List<Map<String, dynamic>>> getCustomerAnalytics(int branchId) async {
    final db = await database;
    return await db.rawQuery('''
      SELECT 
        customer_id, 
        COUNT(*) as frequency, 
        SUM(total) as monetary, 
        MAX(created_at) as last_purchase_date
      FROM sales
      WHERE branch_id = ? AND customer_id IS NOT NULL AND deleted = 0
      GROUP BY customer_id
    ''', [branchId]);
  }

  Future<int> updateCustomer(Customer customer) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'customers',
        customer.toMap(),
        where: 'id = ?',
        whereArgs: [customer.id],
      );
      if (customer.id != null) {
        await _addToSyncQueue('customers', customer.id!, 'UPDATE',
            executor: txn);
      }
      return count;
    });
  }

  Future<int> deleteCustomer(int id) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'customers',
        {
          'deleted': 1,
          'updated_at': DateTime.now().toIso8601String(),
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await _addToSyncQueue('customers', id, 'DELETE', executor: txn);
      return count;
    });
  }

  Future<int> insertCustomerPayment(CustomerPayment payment) async {
    final db = await database;
    return await db.transaction((txn) async {
      // 1. Insert payment
      final id = await _insertWithId(txn, 'customer_payments', payment.toMap());
      await _addToSyncQueue('customer_payments', id, 'INSERT', executor: txn);

      // 2. Update customer total debt
      await txn.rawUpdate('''
        UPDATE customers 
        SET total_debt = total_debt - ?, updated_at = ?, synced = 0
        WHERE id = ?
      ''', [
        payment.amount,
        DateTime.now().toIso8601String(),
        payment.customerId
      ]);
      await _addToSyncQueue('customers', payment.customerId, 'UPDATE',
          executor: txn);

      return id;
    });
  }

  /// Adds a manual credit debt entry for a customer outside of a product sale
  /// (e.g., previous notebook debt, cash advance, reload/service credit).
  /// Stored as a negative amount in `customer_payments` for full ledger history
  /// and cloud sync compatibility, while incrementing `customers.total_debt`.
  Future<int> addCustomerManualDebt({
    required int customerId,
    required double amount,
    String? note,
  }) async {
    if (amount <= 0) throw ArgumentError('Debt amount must be positive');
    final db = await database;
    return await db.transaction((txn) async {
      final now = DateTime.now();
      final ledgerEntry = CustomerPayment(
        customerId: customerId,
        amount: -amount,
        paymentDate: now,
        note: (note != null && note.trim().isNotEmpty)
            ? note.trim()
            : 'Manual debt added',
      );
      final id = await _insertWithId(txn, 'customer_payments', ledgerEntry.toMap());
      await _addToSyncQueue('customer_payments', id, 'INSERT', executor: txn);

      await txn.rawUpdate('''
        UPDATE customers
        SET total_debt = total_debt + ?, updated_at = ?, synced = 0
        WHERE id = ?
      ''', [
        amount,
        now.toIso8601String(),
        customerId,
      ]);
      await _addToSyncQueue('customers', customerId, 'UPDATE', executor: txn);
      return id;
    });
  }

  Future<List<CustomerPayment>> getCustomerPayments(int customerId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'customer_payments',
      where: 'customer_id = ?',
      whereArgs: [customerId],
      orderBy: 'payment_date DESC',
    );
    return List.generate(maps.length, (i) => CustomerPayment.fromMap(maps[i]));
  }

  Future<List<Sale>> getCustomerSales(int customerId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'sales',
      where: 'customer_id = ? AND deleted = ?',
      whereArgs: [customerId, 0],
      orderBy: 'created_at DESC',
    );
    return List.generate(maps.length, (i) => Sale.fromMap(maps[i]));
  }

  Future<void> addDebtToCustomer(int customerId, double amount) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.rawUpdate('''
        UPDATE customers 
        SET total_debt = total_debt + ?, updated_at = ?, synced = 0
        WHERE id = ?
      ''', [amount, DateTime.now().toIso8601String(), customerId]);
      await _addToSyncQueue('customers', customerId, 'UPDATE', executor: txn);
    });
  }

  // ==================== BATCH OPERATIONS ====================

  /// Add new batch for a product
  Future<int> addProductBatch(ProductBatch batch) async {
    final db = await database;

    return await db.transaction((txn) async {
      // Insert batch
      final batchId =
          await _insertWithId(txn, 'product_batches', batch.toMap());
      await _addToSyncQueue('product_batches', batchId, 'INSERT',
          executor: txn);

      // Add barcode to lookup table
      await _safeSetBarcodeLookup(txn, batch.barcode, batch.productId, batchId);

      // Record stock history
      final batchHistoryId = await _insertWithId(txn, 'batch_stock_history', {
        'batch_id': batchId,
        'product_id': batch.productId,
        'quantity_change': batch.stock,
        'type': 'purchase',
        'notes': 'Initial stock for batch ${batch.batchNumber}',
        'created_at': DateTime.now().toIso8601String(),
      });
      await _addToSyncQueue('batch_stock_history', batchHistoryId, 'INSERT',
          executor: txn);

      return batchId;
    });
  }

  /// Update an existing batch
  Future<void> updateProductBatch(ProductBatch batch) async {
    final db = await database;
    await db.transaction((txn) async {
      // 1. Get the current batch from the DB to find its old barcode
      final oldBatchMaps = await txn.query(
        'product_batches',
        where: 'id = ?',
        whereArgs: [batch.id],
        limit: 1,
      );

      double oldStock = 0.0;
      if (oldBatchMaps.isNotEmpty) {
        oldStock = (oldBatchMaps.first['stock'] as num?)?.toDouble() ?? 0.0;
        final oldBarcode = (oldBatchMaps.first['barcode'] as String?)?.trim();
        final newBarcode = batch.barcode.trim();

        if (oldBarcode != null &&
            oldBarcode.isNotEmpty &&
            oldBarcode != newBarcode) {
          // Check if the product's base barcode is the same as the old barcode
          final productMaps = await txn.query(
            'products',
            columns: ['base_barcode'],
            where: 'id = ?',
            whereArgs: [batch.productId],
            limit: 1,
          );

          final baseBarcode = productMaps.isNotEmpty
              ? (productMaps.first['base_barcode'] as String?)?.trim()
              : null;

          if (baseBarcode != null && baseBarcode == oldBarcode) {
            // Revert the old barcode lookup to point only to the product (batch_id = null)
            await txn.update(
              'barcode_lookup',
              {'batch_id': null},
              where: 'barcode = ? AND product_id = ?',
              whereArgs: [oldBarcode, batch.productId],
            );
          } else {
            // Delete the old barcode mapping completely
            await txn.delete(
              'barcode_lookup',
              where: 'barcode = ? AND batch_id = ?',
              whereArgs: [oldBarcode, batch.id],
            );
          }
        }
      }

      // 2. Update the batch in the product_batches table
      await txn.update(
        'product_batches',
        batch.toMap(),
        where: 'id = ?',
        whereArgs: [batch.id],
      );

      // 3. Update/insert the new barcode in lookup table
      await _safeSetBarcodeLookup(
          txn, batch.barcode, batch.productId, batch.id);

      // 4. Record batch_stock_history delta if stock changed so Timeline & Cloud Sync track it
      final stockDiff = batch.stock - oldStock;
      if (oldBatchMaps.isNotEmpty && stockDiff.abs() > 0.0001) {
        final batchHistoryId = await _insertWithId(txn, 'batch_stock_history', {
          'batch_id': batch.id!,
          'product_id': batch.productId,
          'quantity_change': stockDiff,
          'type': stockDiff > 0 ? 'purchase' : 'adjustment',
          'notes': 'Batch ${batch.batchNumber} stock updated ($oldStock -> ${batch.stock})',
          'created_at': DateTime.now().toIso8601String(),
        });
        await _addToSyncQueue('batch_stock_history', batchHistoryId, 'INSERT',
            executor: txn);
      }

      await _addToSyncQueue('product_batches', batch.id!, 'UPDATE',
          executor: txn);
    });
  }

  /// Delete a batch (soft delete)
  Future<void> deleteProductBatch(int id) async {
    final db = await database;
    await db.transaction((txn) async {
      // Find batch details to get the barcode and product ID
      final batchMaps = await txn.query(
        'product_batches',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );

      if (batchMaps.isNotEmpty) {
        final barcode = (batchMaps.first['barcode'] as String?)?.trim();
        final productId = batchMaps.first['product_id'] as int;

        if (barcode != null && barcode.isNotEmpty) {
          // Check if it is the product's base barcode
          final productMaps = await txn.query(
            'products',
            columns: ['base_barcode'],
            where: 'id = ?',
            whereArgs: [productId],
            limit: 1,
          );

          final baseBarcode = productMaps.isNotEmpty
              ? (productMaps.first['base_barcode'] as String?)?.trim()
              : null;

          if (baseBarcode != null && baseBarcode == barcode) {
            // Revert it to point to product (batch_id = null)
            await txn.update(
              'barcode_lookup',
              {'batch_id': null},
              where: 'barcode = ? AND product_id = ?',
              whereArgs: [barcode, productId],
            );
          } else {
            // Delete it from barcode lookup
            await txn.delete(
              'barcode_lookup',
              where: 'batch_id = ?',
              whereArgs: [id],
            );
          }
        } else {
          // No barcode, just delete any batch lookup entries
          await txn.delete(
            'barcode_lookup',
            where: 'batch_id = ?',
            whereArgs: [id],
          );
        }
      } else {
        // Fallback
        await txn.delete(
          'barcode_lookup',
          where: 'batch_id = ?',
          whereArgs: [id],
        );
      }

      final currentBarcode = batchMaps.isNotEmpty
          ? (batchMaps.first['barcode'] as String?)?.trim() ?? ''
          : '';
      final updatedBarcode =
          currentBarcode.isNotEmpty && !currentBarcode.startsWith('deleted_')
              ? 'deleted_${id}_$currentBarcode'
              : currentBarcode;

      await txn.update(
        'product_batches',
        {
          'deleted': 1,
          'synced': 0,
          'barcode': updatedBarcode,
        },
        where: 'id = ?',
        whereArgs: [id],
      );

      await _addToSyncQueue('product_batches', id, 'DELETE', executor: txn);
    });
  }

  /// Free up the barcode of a deleted batch by renaming it
  Future<void> freeDeletedBatchBarcode(int batchId, String barcode) async {
    final db = await database;
    await db.update(
      'product_batches',
      {'barcode': 'deleted_${batchId}_${barcode.trim()}'},
      where: 'id = ? AND deleted = 1',
      whereArgs: [batchId],
    );
  }

  /// Get all batches for a product
  Future<List<ProductBatch>> getProductBatches(int productId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'product_batches',
      where: 'product_id = ? AND deleted = ?',
      whereArgs: [productId, 0],
      orderBy:
          'CASE WHEN expiry_date IS NULL THEN 1 ELSE 0 END ASC, expiry_date ASC', // FEFO - NULLs last
    );
    return List.generate(maps.length, (i) => ProductBatch.fromMap(maps[i]));
  }

  /// Bulk fetch batches for multiple products in chunked SQLite queries (eliminates N+1 lag).
  Future<Map<int, List<ProductBatch>>> getBatchesForProducts(
      List<int> productIds) async {
    final result = <int, List<ProductBatch>>{};
    if (productIds.isEmpty) return result;
    final db = await database;
    const chunkSize = 500;
    for (var i = 0; i < productIds.length; i += chunkSize) {
      final chunk = productIds.sublist(
        i,
        i + chunkSize > productIds.length ? productIds.length : i + chunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final maps = await db.query(
        'product_batches',
        where: 'product_id IN ($placeholders) AND deleted = ?',
        whereArgs: [...chunk, 0],
        orderBy:
            'CASE WHEN expiry_date IS NULL THEN 1 ELSE 0 END ASC, expiry_date ASC',
      );
      for (final m in maps) {
        final batch = ProductBatch.fromMap(m);
        result.putIfAbsent(batch.productId, () => []).add(batch);
      }
    }
    return result;
  }

  /// Get batches with available stock for a product (sorted by expiry)
  Future<List<ProductBatch>> getAvailableBatches(int productId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'product_batches',
      where: 'product_id = ? AND deleted = ? AND stock > ?',
      whereArgs: [productId, 0, 0],
      orderBy:
          'CASE WHEN expiry_date IS NULL THEN 1 ELSE 0 END ASC, expiry_date ASC',
    );
    return List.generate(maps.length, (i) => ProductBatch.fromMap(maps[i]));
  }

  /// Find batch by barcode directly from the product_batches table (including deleted ones)
  Future<ProductBatch?> getBatchByBarcodeDirect(String barcode,
      {bool includeDeleted = true}) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'product_batches',
      where: includeDeleted ? 'barcode = ?' : 'barcode = ? AND deleted = 0',
      whereArgs: [barcode.trim()],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return ProductBatch.fromMap(maps.first);
  }

  /// Find batch by barcode
  Future<ProductBatch?> getBatchByBarcode(String barcode) async {
    final db = await database;

    // First, lookup batch_id from barcode
    final lookup = await db.query(
      'barcode_lookup',
      where: 'barcode = ?',
      whereArgs: [barcode],
      limit: 1,
    );

    if (lookup.isEmpty || lookup.first['batch_id'] == null) return null;

    final batchId = lookup.first['batch_id'] as int;

    // Get batch details
    final List<Map<String, dynamic>> maps = await db.query(
      'product_batches',
      where: 'id = ? AND deleted = ?',
      whereArgs: [batchId, 0],
      limit: 1,
    );

    if (maps.isEmpty) return null;
    return ProductBatch.fromMap(maps.first);
  }

  /// Find product by any barcode (base or batch)
  Future<Map<String, dynamic>?> findByBarcode(String barcode) async {
    final db = await database;
    final cleanBarcode = barcode.trim();
    if (cleanBarcode.isEmpty) return null;

    // 1. Lookup in barcode_lookup table
    final lookup = await db.query(
      'barcode_lookup',
      where: 'barcode = ?',
      whereArgs: [cleanBarcode],
      limit: 1,
    );

    if (lookup.isNotEmpty) {
      final productId = lookup.first['product_id'] as int;
      final batchId = lookup.first['batch_id'] as int?;

      // Get product
      final product = await getProductById(productId);
      if (product != null) {
        // Get batch if specified
        ProductBatch? batch;
        if (batchId != null) {
          final batchMaps = await db.query(
            'product_batches',
            where: 'id = ? AND deleted = ?',
            whereArgs: [batchId, 0],
            limit: 1,
          );
          if (batchMaps.isNotEmpty) {
            batch = ProductBatch.fromMap(batchMaps.first);
          }
        }

        return {
          'product': product,
          'batch': batch,
        };
      }
    }

    // 2. Fallback: Search products table directly by base_barcode
    final productMaps = await db.query(
      'products',
      where: 'base_barcode = ? AND deleted = 0',
      whereArgs: [cleanBarcode],
      limit: 1,
    );
    if (productMaps.isNotEmpty) {
      final product = Product.fromMap(productMaps.first);
      return {
        'product': product,
        'batch': null,
      };
    }

    // 3. Fallback: Search product_batches table directly by barcode
    final batchMaps = await db.query(
      'product_batches',
      where: 'barcode = ? AND deleted = 0',
      whereArgs: [cleanBarcode],
      limit: 1,
    );
    if (batchMaps.isNotEmpty) {
      final batch = ProductBatch.fromMap(batchMaps.first);
      final product = await getProductById(batch.productId);
      if (product != null) {
        return {
          'product': product,
          'batch': batch,
        };
      }
    }

    return null;
  }

  /// Rebuild the barcode lookup table from products and batches in small chunks to prevent locking the database.
  Future<void> rebuildBarcodeLookup() async {
    final db = await database;

    // Fetch products and batches outside of transaction to keep locks short
    final products = await db.query('products', where: 'deleted = 0');
    final batches = await db.query('product_batches', where: 'deleted = 0');

    final List<Map<String, dynamic>> rowsToInsert = [];
    final Set<String> processedBarcodes = {};

    // Index primary product barcodes
    for (var p in products) {
      final barcode = p['base_barcode'] as String?;
      if (barcode != null && barcode.isNotEmpty) {
        final trimmed = barcode.trim();
        if (!processedBarcodes.contains(trimmed)) {
          processedBarcodes.add(trimmed);
          rowsToInsert.add({
            'barcode': trimmed,
            'product_id': p['id'],
            'batch_id': null,
            'is_primary': 1,
            'created_at': DateTime.now().toIso8601String(),
          });
        }
      }
    }

    // Index batch barcodes
    for (var b in batches) {
      final barcode = b['barcode'] as String?;
      if (barcode != null && barcode.isNotEmpty) {
        final trimmed = barcode.trim();
        if (!processedBarcodes.contains(trimmed)) {
          processedBarcodes.add(trimmed);
          rowsToInsert.add({
            'barcode': trimmed,
            'product_id': b['product_id'],
            'batch_id': b['id'],
            'is_primary': 0,
            'created_at': DateTime.now().toIso8601String(),
          });
        }
      }
    }

    // Clear existing lookups in a quick transaction
    await db.transaction((txn) async {
      await txn.delete('barcode_lookup');
    });

    // Insert in chunks of 50 to avoid locking the database for too long
    const int chunkSize = 50;
    for (var i = 0; i < rowsToInsert.length; i += chunkSize) {
      final end = (i + chunkSize < rowsToInsert.length)
          ? i + chunkSize
          : rowsToInsert.length;
      final chunk = rowsToInsert.sublist(i, end);

      await db.transaction((txn) async {
        final batch = txn.batch();
        for (var row in chunk) {
          batch.insert('barcode_lookup', row);
        }
        await batch.commit(noResult: true);
      });

      // Yield thread control after each chunk
      await Future.delayed(const Duration(milliseconds: 10));
    }
  }

  /// Update batch stock
  Future<void> updateBatchStock(int batchId, double newStock, String type,
      {int? referenceId, String? notes}) async {
    if (newStock < 0) {
      throw ArgumentError.value(
          newStock, 'newStock', 'Batch stock cannot be negative');
    }
    final db = await database;

    await db.transaction((txn) async {
      // Get current stock
      final batch = await txn.query(
        'product_batches',
        where: 'id = ?',
        whereArgs: [batchId],
        limit: 1,
      );

      if (batch.isEmpty) return;

      final oldStock = (batch.first['stock'] as num?)?.toDouble() ?? 0.0;
      final productId = batch.first['product_id'] as int;
      final quantityChange = newStock - oldStock;

      // Update stock
      await txn.update(
        'product_batches',
        {
          'stock': newStock,
          'updated_at': DateTime.now().toIso8601String(),
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [batchId],
      );
      await _addToSyncQueue('product_batches', batchId, 'UPDATE',
          executor: txn);

      // Record history
      final batchHistoryId = await _insertWithId(txn, 'batch_stock_history', {
        'batch_id': batchId,
        'product_id': productId,
        'quantity_change': quantityChange,
        'type': type,
        'reference_id': referenceId,
        'notes': notes,
        'created_at': DateTime.now().toIso8601String(),
      });
      await _addToSyncQueue('batch_stock_history', batchHistoryId, 'INSERT',
          executor: txn);
    });
  }

  /// Get all inventory items with expiry tracking (from both product_batches and direct products)
  Future<List<StockExpiryItem>> getAllStockExpiryItems(
      {int branchId = 1}) async {
    final db = await database;

    // 1. Query all batch-tracked items with expiry date and stock > 0
    final List<Map<String, dynamic>> batchMaps = await db.rawQuery('''
      SELECT 
        b.id AS batch_id,
        b.product_id,
        b.batch_number,
        b.barcode AS batch_barcode,
        b.stock AS batch_stock,
        b.expiry_date AS batch_expiry_date,
        b.purchase_date AS batch_purchase_date,
        b.purchase_price AS batch_purchase_price,
        p.name AS product_name,
        p.name_sinhala,
        p.name_english,
        p.base_barcode,
        p.category,
        p.unit,
        p.price,
        p.cost_price,
        p.track_batches
      FROM product_batches b
      JOIN products p ON b.product_id = p.id
      WHERE (b.branch_id = ? OR ? = 0) 
        AND b.deleted = 0 
        AND b.stock > 0 
        AND b.expiry_date IS NOT NULL 
        AND TRIM(b.expiry_date) != ''
        AND p.deleted = 0
      ORDER BY b.expiry_date ASC
    ''', [branchId, branchId]);

    // 2. Query simple products with direct expiry date and stock > 0 (track_batches = 0)
    final List<Map<String, dynamic>> productMaps = await db.rawQuery('''
      SELECT 
        NULL AS batch_id,
        p.id AS product_id,
        NULL AS batch_number,
        p.base_barcode AS batch_barcode,
        p.stock AS batch_stock,
        p.expiry_date AS batch_expiry_date,
        NULL AS batch_purchase_date,
        p.cost_price AS batch_purchase_price,
        p.name AS product_name,
        p.name_sinhala,
        p.name_english,
        p.base_barcode,
        p.category,
        p.unit,
        p.price,
        p.cost_price,
        p.track_batches
      FROM products p
      WHERE (p.branch_id = ? OR ? = 0)
        AND p.deleted = 0
        AND p.track_batches = 0
        AND p.stock > 0
        AND p.expiry_date IS NOT NULL
        AND TRIM(p.expiry_date) != ''
      ORDER BY p.expiry_date ASC
    ''', [branchId, branchId]);

    final List<StockExpiryItem> items = [];
    for (final m in batchMaps) {
      try {
        items.add(StockExpiryItem.fromMap(m));
      } catch (e) {
        debugPrint('Error parsing batch expiry item: $e');
      }
    }
    for (final m in productMaps) {
      try {
        items.add(StockExpiryItem.fromMap(m));
      } catch (e) {
        debugPrint('Error parsing product expiry item: $e');
      }
    }

    return items;
  }

  /// Get expiring batches (within specified days, excluding already expired)
  Future<List<Map<String, dynamic>>> getExpiringBatches(
      int daysThreshold, int branchId) async {
    final db = await database;
    final now = DateTime.now();
    final todayStr = DateTime(now.year, now.month, now.day).toIso8601String();
    final String thresholdDate =
        now.add(Duration(days: daysThreshold)).toIso8601String();

    return await db.rawQuery('''
      SELECT b.*, b.id AS batch_id, p.name as product_name, p.name_sinhala, p.category, p.unit
      FROM product_batches b
      JOIN products p ON b.product_id = p.id
      WHERE (b.branch_id = ? OR ? = 0) 
        AND b.deleted = 0 
        AND b.stock > 0 
        AND b.expiry_date >= ? 
        AND b.expiry_date <= ? 
      ORDER BY b.expiry_date ASC
    ''', [branchId, branchId, todayStr, thresholdDate]);
  }

  /// Get expired batches
  Future<List<Map<String, dynamic>>> getExpiredBatches(int branchId) async {
    final db = await database;
    final now = DateTime.now();
    final todayStr = DateTime(now.year, now.month, now.day).toIso8601String();

    return await db.rawQuery('''
      SELECT b.*, b.id AS batch_id, p.name as product_name, p.name_sinhala, p.category, p.unit
      FROM product_batches b
      JOIN products p ON b.product_id = p.id
      WHERE (b.branch_id = ? OR ? = 0) 
        AND b.deleted = 0 
        AND b.stock > 0 
        AND b.expiry_date < ? 
      ORDER BY b.expiry_date ASC
    ''', [branchId, branchId, todayStr]);
  }

  /// Get product with all batches
  Future<Product?> getProductWithBatches(int productId) async {
    final product = await getProductById(productId);
    if (product == null) return null;

    final batches = await getProductBatches(productId);

    // Calculate total stock
    double totalStock = 0.0;
    if (batches.isNotEmpty) {
      totalStock = batches.fold(0.0, (sum, batch) => sum + batch.stock);
    }

    return product.copyWith(
      batches: batches,
      totalStock: totalStock,
    );
  }

  /// Get items for a specific sale
  Future<List<SaleItem>> getSaleItems(int saleId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'sale_items',
      where: 'sale_id = ?',
      whereArgs: [saleId],
    );
    return List.generate(maps.length, (i) => SaleItem.fromMap(maps[i]));
  }

  /// Sell from batches (FEFO logic - First Expire First Out)
  Future<List<Map<String, dynamic>>> sellFromBatches(
      int productId, double quantityToSell) async {
    // Get available batches sorted by expiry
    final batches = await getAvailableBatches(productId);

    if (batches.isEmpty) {
      throw Exception('No stock available for this product');
    }

    final totalAvailable = batches.fold(0.0, (sum, batch) => sum + batch.stock);
    if (totalAvailable < quantityToSell) {
      throw Exception(
          'Insufficient stock. Available: $totalAvailable, Required: $quantityToSell');
    }

    List<Map<String, dynamic>> soldBatches = [];
    double remaining = quantityToSell;

    for (var batch in batches) {
      if (remaining <= 0) break;

      final takeFromBatch = remaining > batch.stock ? batch.stock : remaining;

      soldBatches.add({
        'batch_id': batch.id,
        'batch_number': batch.batchNumber,
        'quantity': takeFromBatch,
        'barcode': batch.barcode,
      });

      remaining -= takeFromBatch;
    }

    return soldBatches;
  }

  // ==================== SUPPLIER OPERATIONS ====================

  Future<int> insertSupplier(Supplier supplier) async {
    final db = await database;
    return await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'suppliers', supplier.toMap());
      await _addToSyncQueue('suppliers', id, 'INSERT', executor: txn);
      return id;
    });
  }

  Future<List<Supplier>> getAllSuppliers(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'suppliers',
      where: 'branch_id = ? AND deleted = ?',
      whereArgs: [branchId, 0],
      orderBy: 'name ASC',
    );
    return List.generate(maps.length, (i) => Supplier.fromMap(maps[i]));
  }

  Future<int> updateSupplier(Supplier supplier) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'suppliers',
        supplier.toMap(),
        where: 'id = ?',
        whereArgs: [supplier.id],
      );
      if (supplier.id != null) {
        await _addToSyncQueue('suppliers', supplier.id!, 'UPDATE',
            executor: txn);
      }
      return count;
    });
  }

  Future<int> deleteSupplier(int id) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'suppliers',
        {'deleted': 1, 'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [id],
      );
      await _addToSyncQueue('suppliers', id, 'DELETE', executor: txn);
      return count;
    });
  }

  /// Batch-aware inventory cost valuation:
  /// - Batch-tracked products: SUM(batch.stock * COALESCE(batch.purchase_price, product.cost_price, 0))
  /// - Legacy non-batch products: SUM(product.stock * COALESCE(product.cost_price, 0))
  Future<double> getBatchAwareInventoryValuation(int branchId) async {
    final db = await database;
    final batchRes = await db.rawQuery('''
      SELECT COALESCE(SUM(b.stock * COALESCE(b.purchase_price, p.cost_price, 0.0)), 0.0) AS val
      FROM product_batches b
      INNER JOIN products p ON p.id = b.product_id
      WHERE p.deleted = 0 AND p.type = 'product' AND p.track_batches = 1
        AND b.deleted = 0 AND b.stock > 0
        AND (? = 0 OR b.branch_id = ?)
    ''', [branchId, branchId]);
    final batchVal = (batchRes.first['val'] as num?)?.toDouble() ?? 0.0;

    final legacyRes = await db.rawQuery('''
      SELECT COALESCE(SUM(p.stock * COALESCE(p.cost_price, 0.0)), 0.0) AS val
      FROM products p
      WHERE p.deleted = 0 AND p.type = 'product' AND p.track_batches = 0
        AND p.stock > 0
        AND (? = 0 OR p.branch_id = ?)
    ''', [branchId, branchId]);
    final legacyVal = (legacyRes.first['val'] as num?)?.toDouble() ?? 0.0;

    return batchVal + legacyVal;
  }

  // ==================== PURCHASE OPERATIONS ====================

  Future<int> insertPurchase(Purchase purchase) async {
    final db = await database;
    return await db.transaction((txn) async {
      final purchaseId =
          await _insertWithId(txn, 'purchases', purchase.toMap());

      for (var item in purchase.items) {
        await _insertWithId(txn, 'purchase_items', {
          ...item.toMap(),
          'purchase_id': purchaseId,
        });
      }

      // Only update stock immediately if status is already "Received"
      if (purchase.status == "Received") {
        await _processPurchaseReceipt(txn, purchaseId, purchase);
      }

      await _addToSyncQueue('purchases', purchaseId, 'INSERT', executor: txn);
      return purchaseId;
    });
  }

  Future<void> _processPurchaseReceipt(
      Transaction txn, int purchaseId, Purchase purchase,
      {Map<int, double>? partialQuantities}) async {
    final items = purchase.items;
    final nowIso = DateTime.now().toIso8601String();

    String? supplierName;
    if (purchase.supplierId != null) {
      final supRows = await txn.query('suppliers',
          columns: ['name'],
          where: 'id = ?',
          whereArgs: [purchase.supplierId],
          limit: 1);
      if (supRows.isNotEmpty) {
        supplierName = supRows.first['name'] as String?;
      }
    }

    for (var item in items) {
      final double qtyToReceive = partialQuantities != null && item.id != null
          ? (partialQuantities[item.id!] ?? 0.0)
          : item.quantity;
      if (qtyToReceive <= 0) continue;

      final prodRows = await txn.query('products',
          columns: [
            'base_barcode',
            'price',
            'cost_price',
            'stock',
            'track_batches',
            'production_date',
            'expiry_date',
            'created_at',
          ],
          where: 'id = ?',
          whereArgs: [item.productId],
          limit: 1);
      final String? prodBarcode =
          prodRows.isNotEmpty ? prodRows.first['base_barcode'] as String? : null;
      final double? prodPrice = prodRows.isNotEmpty
          ? (prodRows.first['price'] as num?)?.toDouble()
          : null;
      final double? prodCost = prodRows.isNotEmpty
          ? (prodRows.first['cost_price'] as num?)?.toDouble()
          : null;
      final double prevStock = prodRows.isNotEmpty
          ? (prodRows.first['stock'] as num?)?.toDouble() ?? 0.0
          : 0.0;
      final bool hasBatchInput =
          item.batchNumber != null && item.batchNumber!.trim().isNotEmpty;

      // 1. Update product stock (and enable track_batches when a batch is received)
      if (hasBatchInput) {
        await txn.rawUpdate(
            'UPDATE products SET stock = stock + ?, track_batches = 1, updated_at = ?, synced = 0 WHERE id = ?',
            [qtyToReceive, nowIso, item.productId]);
      } else {
        await txn.rawUpdate(
            'UPDATE products SET stock = stock + ?, updated_at = ?, synced = 0 WHERE id = ?',
            [qtyToReceive, nowIso, item.productId]);
      }
      await _addToSyncQueue('products', item.productId, 'UPDATE',
          executor: txn);

      // 2. Create or update batch if batch info provided
      if (hasBatchInput) {
        // Preserve existing non-batch stock as an Old Batch so both old & new batches appear
        final existingAnyBatches = await txn.query(
          'product_batches',
          columns: ['id'],
          where: 'branch_id = ? AND product_id = ? AND deleted = 0',
          whereArgs: [purchase.branchId, item.productId],
          limit: 1,
        );
        if (existingAnyBatches.isEmpty && prevStock > 0) {
          final oldBatchNum = 'OLD-${item.productId}';
          final oldBarcode = (prodBarcode != null && prodBarcode.trim().isNotEmpty)
              ? prodBarcode.trim()
              : oldBatchNum;
          final oldBatchId = await _insertWithId(txn, 'product_batches', {
            'branch_id': purchase.branchId,
            'product_id': item.productId,
            'batch_number': oldBatchNum,
            'barcode': oldBarcode,
            'stock': prevStock,
            'initial_stock': prevStock,
            'purchase_date': prodRows.first['created_at'] as String? ?? nowIso,
            'purchase_price': prodCost ?? 0.0,
            'selling_price': prodPrice ?? 0.0,
            'production_date': prodRows.first['production_date'] as String?,
            'expiry_date': prodRows.first['expiry_date'] as String?,
            'notes': 'Previous stock converted to Old Batch',
            'created_at': prodRows.first['created_at'] as String? ?? nowIso,
            'updated_at': nowIso,
            'synced': 0,
            'deleted': 0,
          });
          await _addToSyncQueue('product_batches', oldBatchId, 'INSERT',
              executor: txn);
        }

        final batchNum = item.batchNumber!.trim();
        final List<Map<String, dynamic>> existingBatch = await txn.query(
            'product_batches',
            where:
                'branch_id = ? AND product_id = ? AND batch_number = ? AND deleted = 0',
            whereArgs: [purchase.branchId, item.productId, batchNum],
            limit: 1);

        int batchId;
        if (existingBatch.isNotEmpty) {
          batchId = existingBatch.first['id'] as int;
          await txn.rawUpdate(
              'UPDATE product_batches SET stock = stock + ?, updated_at = ?, synced = 0 WHERE id = ?',
              [qtyToReceive, nowIso, batchId]);
          await _addToSyncQueue('product_batches', batchId, 'UPDATE',
              executor: txn);
        } else {
          final String barcode =
              (item.barcode != null && item.barcode!.trim().isNotEmpty)
                  ? item.barcode!.trim()
                  : ((prodBarcode != null && prodBarcode.trim().isNotEmpty)
                      ? prodBarcode.trim()
                      : batchNum);
          batchId = await _insertWithId(txn, 'product_batches', {
            'branch_id': purchase.branchId,
            'product_id': item.productId,
            'batch_number': batchNum,
            'barcode': barcode,
            'supplier_name': supplierName,
            'stock': qtyToReceive,
            'initial_stock': qtyToReceive,
            'purchase_date': purchase.date.toIso8601String(),
            'purchase_price': item.costPrice,
            'selling_price': item.sellingPrice ?? prodPrice,
            'production_date': item.productionDate?.toIso8601String(),
            'expiry_date': item.expiryDate?.toIso8601String(),
            'created_at': nowIso,
            'updated_at': nowIso,
            'synced': 0,
            'deleted': 0,
          });
          await _addToSyncQueue('product_batches', batchId, 'INSERT',
              executor: txn);

          await _safeSetBarcodeLookup(txn, barcode, item.productId, batchId);
        }

        // Log Batch Stock History
        final batchHistoryId =
            await _insertWithId(txn, 'batch_stock_history', {
          'branch_id': purchase.branchId,
          'batch_id': batchId,
          'product_id': item.productId,
          'quantity_change': qtyToReceive,
          'type': 'purchase',
          'reference_id': purchaseId,
          'employee_id': purchase.employeeId,
          'notes': 'Purchase #$purchaseId',
          'created_at': nowIso,
        });
        await _addToSyncQueue('batch_stock_history', batchHistoryId, 'INSERT',
            executor: txn);
      }

      // 3. Log Stock History
      final historyId = await _insertWithId(txn, 'stock_history', {
        'branch_id': purchase.branchId,
        'product_id': item.productId,
        'quantity_change': qtyToReceive,
        'type': 'purchase',
        'reference_id': purchaseId,
        'employee_id': purchase.employeeId,
        'notes': 'Purchase #$purchaseId',
        'created_at': nowIso,
      });
      await _addToSyncQueue('stock_history', historyId, 'INSERT',
          executor: txn);

      // Update received_quantity on purchase_item if persisted
      if (item.id != null) {
        await txn.rawUpdate(
          'UPDATE purchase_items SET received_quantity = COALESCE(received_quantity, 0.0) + ? WHERE id = ?',
          [qtyToReceive, item.id],
        );
      }
    }
  }

  Future<void> receivePurchase(int purchaseId) async {
    final db = await database;
    await db.transaction((txn) async {
      final purchaseMap = await txn.query('purchases',
          where: 'id = ?', whereArgs: [purchaseId], limit: 1);
      if (purchaseMap.isEmpty) return;

      // Idempotency guard: never re-receive an already Received GRN
      if (purchaseMap.first['status'] == 'Received') return;

      final itemMaps = await txn.query('purchase_items',
          where: 'purchase_id = ?', whereArgs: [purchaseId]);
      final List<PurchaseItem> items =
          itemMaps.map((m) => PurchaseItem.fromMap(m)).toList();
      final purchase = Purchase.fromMap(purchaseMap.first, items: items);

      // Receive only remaining unreceived quantities
      final Map<int, double> remainingMap = {};
      for (final item in items) {
        if (item.id != null) {
          final rem = item.quantity - (item.receivedQuantity ?? 0.0);
          if (rem > 0) remainingMap[item.id!] = rem;
        }
      }

      await _processPurchaseReceipt(txn, purchaseId, purchase,
          partialQuantities: remainingMap.isEmpty ? null : remainingMap);
      await txn.update(
          'purchases',
          {'status': 'Received', 'synced': 0},
          where: 'id = ?',
          whereArgs: [purchaseId]);
      await _addToSyncQueue('purchases', purchaseId, 'UPDATE', executor: txn);
    });
  }

  /// Partial goods receiving for a Pending/Partial purchase order.
  Future<void> receivePurchasePartial(
      int purchaseId, Map<int, double> receivedQuantities) async {
    final db = await database;
    await db.transaction((txn) async {
      final purchaseMap = await txn.query('purchases',
          where: 'id = ?', whereArgs: [purchaseId], limit: 1);
      if (purchaseMap.isEmpty) return;
      if (purchaseMap.first['status'] == 'Received') return;

      final itemMaps = await txn.query('purchase_items',
          where: 'purchase_id = ?', whereArgs: [purchaseId]);
      final List<PurchaseItem> items =
          itemMaps.map((m) => PurchaseItem.fromMap(m)).toList();
      final purchase = Purchase.fromMap(purchaseMap.first, items: items);

      // Clamp quantities to remaining unreceived amount
      final Map<int, double> validQuantities = {};
      for (final item in items) {
        if (item.id == null) continue;
        final requested = receivedQuantities[item.id!] ?? 0.0;
        final remaining = item.quantity - (item.receivedQuantity ?? 0.0);
        if (requested > 0 && remaining > 0) {
          validQuantities[item.id!] =
              requested > remaining ? remaining : requested;
        }
      }
      if (validQuantities.isEmpty) return;

      await _processPurchaseReceipt(txn, purchaseId, purchase,
          partialQuantities: validQuantities);

      // Check if all items are now fully received
      final updatedItems = await txn.query('purchase_items',
          where: 'purchase_id = ?', whereArgs: [purchaseId]);
      final allReceived = updatedItems.every((m) {
        final ordered = (m['quantity'] as num?)?.toDouble() ?? 0.0;
        final rec = (m['received_quantity'] as num?)?.toDouble() ?? 0.0;
        return rec + 0.0001 >= ordered;
      });

      await txn.update(
        'purchases',
        {'status': allReceived ? 'Received' : 'Partial', 'synced': 0},
        where: 'id = ?',
        whereArgs: [purchaseId],
      );
      await _addToSyncQueue('purchases', purchaseId, 'UPDATE', executor: txn);
    });
  }

  Future<void> updatePurchase(Purchase purchase) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update('purchases', purchase.toMap(),
          where: 'id = ?', whereArgs: [purchase.id]);
      await txn.delete('purchase_items',
          where: 'purchase_id = ?', whereArgs: [purchase.id]);
      for (var item in purchase.items) {
        await _insertWithId(txn, 'purchase_items', {
          ...item.toMap(),
          'purchase_id': purchase.id,
        });
      }
      await _addToSyncQueue('purchases', purchase.id!, 'UPDATE', executor: txn);
    });
  }

  Future<void> deletePurchase(int id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update('purchases', {'deleted': 1},
          where: 'id = ?', whereArgs: [id]);
      await _addToSyncQueue('purchases', id, 'UPDATE', executor: txn);
    });
  }

  Future<List<Purchase>> getAllPurchases({int? branchId}) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'purchases',
      where: branchId != null ? 'branch_id = ? AND deleted = 0' : 'deleted = 0',
      whereArgs: branchId != null ? [branchId] : null,
      orderBy: 'date DESC',
    );

    final List<Purchase> purchases = [];
    for (var m in maps) {
      final itemMaps = await db.query('purchase_items',
          where: 'purchase_id = ?', whereArgs: [m['id']]);
      purchases.add(Purchase.fromMap(m,
          items: itemMaps.map((i) => PurchaseItem.fromMap(i)).toList()));
    }
    return purchases;
  }

  Future<List<Purchase>> getPurchasesBySupplier(int supplierId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'purchases',
      where: 'supplier_id = ? AND deleted = ?',
      whereArgs: [supplierId, 0],
      orderBy: 'date DESC',
    );
    return List.generate(maps.length, (i) => Purchase.fromMap(maps[i]));
  }

  // ==================== REPORTING & ANALYTICS ====================

  /// Get daily sales for a specific period (for charts)
  Future<List<Map<String, dynamic>>> getDailySalesForPeriod(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    final result = await db.rawQuery('''
      SELECT 
        DATE(created_at) as date,
        SUM(total) as revenue,
        COUNT(*) as count
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at BETWEEN ? AND ?
      GROUP BY DATE(created_at)
      ORDER BY DATE(created_at) ASC
    ''', [branchId, branchId, startDate, endDate]);

    return result.map((row) {
      final map = Map<String, dynamic>.from(row);
      map['revenue'] = (map['revenue'] as num?)?.toDouble() ?? 0.0;
      map['count'] = (map['count'] as num?)?.toInt() ?? 0;
      return map;
    }).toList();
  }

  /// Get Profit & Loss summary for a period
  Future<Map<String, dynamic>> getProfitLossSummary(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    // 1. Total Revenue
    final revResult = await db.rawQuery('''
      SELECT SUM(total) as revenue 
      FROM sales 
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at BETWEEN ? AND ?
    ''', [branchId, branchId, startDate, endDate]);
    final double revenue =
        (revResult.first['revenue'] as num?)?.toDouble() ?? 0.0;

    // 2. Total Cost (COGS) for Sales
    final costResult = await db.rawQuery('''
      SELECT SUM(si.cost_price * si.quantity) as cogs
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
    ''', [branchId, branchId, startDate, endDate]);
    double cogs = (costResult.first['cogs'] as num?)?.toDouble() ?? 0.0;

    // 2.5 Deduct Restockable Returns from COGS
    final restockableCostResult = await db.rawQuery('''
      SELECT SUM(p.cost_price * sri.quantity) as restock_cogs
      FROM sales_return_items sri
      JOIN products p ON sri.product_id = p.id
      JOIN sales_returns sr ON sri.return_id = sr.id
      WHERE (sr.branch_id = ? OR ? = 0) AND sr.return_date BETWEEN ? AND ?
        AND sri.condition = 'restockable'
    ''', [branchId, branchId, startDate, endDate]);
    final double restockCogs =
        (restockableCostResult.first['restock_cogs'] as num?)?.toDouble() ??
            0.0;

    cogs = cogs - restockCogs;

    // 3. Refunds
    final refundResult = await db.rawQuery('''
      SELECT SUM(refund_amount) as total_refunds
      FROM sales_returns
      WHERE (branch_id = ? OR ? = 0) AND return_date BETWEEN ? AND ?
    ''', [branchId, branchId, startDate, endDate]);
    final double refunds =
        (refundResult.first['total_refunds'] as num?)?.toDouble() ?? 0.0;

    // 4. Total Discounts
    final billDiscountResult = await db.rawQuery('''
      SELECT SUM(discount) as total_bill_discount
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at BETWEEN ? AND ?
    ''', [branchId, branchId, startDate, endDate]);
    final double billDiscounts =
        (billDiscountResult.first['total_bill_discount'] as num?)?.toDouble() ??
            0.0;

    final itemDiscountResultCorrect = await db.rawQuery('''
        SELECT SUM(si.discount) as total_item_discount
        FROM sale_items si
        JOIN sales s ON si.sale_id = s.id
        WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
    ''', [branchId, branchId, startDate, endDate]);
    final double itemDiscountsCorrect =
        (itemDiscountResultCorrect.first['total_item_discount'] as num?)
                ?.toDouble() ??
            0.0;

    final double totalDiscounts = billDiscounts + itemDiscountsCorrect;
    final double netRevenue = revenue - refunds;

    return {
      'revenue': netRevenue,
      'gross_revenue': revenue + totalDiscounts,
      'cogs': cogs,
      'refunds': refunds,
      'discounts': totalDiscounts,
      'profit': netRevenue - cogs,
    };
  }

  /// Get summary profitability metrics (GP/NP/Margins)
  Future<Map<String, dynamic>> getSummaryProfitability(
      DateTime start, DateTime end, int branchId) async {
    final pl = await getProfitLossSummary(start, end, branchId);

    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    // Fetch Operating Expenses
    final expResult = await db.rawQuery('''
      SELECT SUM(amount) as total_expenses 
      FROM expenses 
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND date BETWEEN ? AND ?
    ''', [branchId, branchId, startDate, endDate]);
    final double expenses =
        (expResult.first['total_expenses'] as num?)?.toDouble() ?? 0.0;

    final double grossProfit = pl['profit'] ?? 0.0;
    final double netProfit = grossProfit - expenses;
    final double revenue = pl['revenue'] ?? 0.0;
    final double grossRevenue = pl['gross_revenue'] ?? 0.0;
    final double cogs = pl['cogs'] ?? 0.0;

    return {
      'revenue': revenue,
      'gross_revenue': grossRevenue,
      'cogs': cogs,
      'gross_profit': grossProfit,
      'net_profit': netProfit,
      'operating_expenses': expenses,
      'gross_margin': revenue > 0 ? (grossProfit / revenue) * 100 : 0.0,
      'net_margin': revenue > 0 ? (netProfit / revenue) * 100 : 0.0,
      'expense_ratio': revenue > 0 ? (expenses / revenue) * 100 : 0.0,
    };
  }

  /// Get profitability breakdown by category
  Future<List<Map<String, dynamic>>> getCategoryProfitability(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    return await db.rawQuery('''
    SELECT 
      p.category,
      SUM(si.total) as revenue,
      SUM(si.cost_price * si.quantity) as cogs,
      SUM(si.total - (si.cost_price * si.quantity)) as profit,
      SUM(si.quantity) as quantity
    FROM sale_items si
    JOIN sales s ON si.sale_id = s.id
    JOIN products p ON si.product_id = p.id
    WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
    GROUP BY p.category
    ORDER BY profit DESC
  ''', [branchId, branchId, startDate, endDate]);
  }

  /// Get top profitable products (Contribution Margin)
  Future<List<Map<String, dynamic>>> getTopProfitableProducts(
      int limit, DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    return await db.rawQuery('''
    SELECT 
      si.product_name,
      SUM(si.total) as revenue,
      SUM(si.cost_price * si.quantity) as cogs,
      SUM(si.total - (si.cost_price * si.quantity)) as profit,
      SUM(si.quantity) as quantity
    FROM sale_items si
    JOIN sales s ON si.sale_id = s.id
    WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
    GROUP BY si.product_id
    ORDER BY profit DESC
    LIMIT ?
  ''', [branchId, branchId, startDate, endDate, limit]);
  }

  /// Get operational expenses summary for the period
  Future<List<Map<String, dynamic>>> getOperatingExpensesSummary(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    return await db.rawQuery('''
    SELECT 
      category,
      SUM(amount) as total_amount,
      COUNT(*) as count
    FROM expenses
    WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND date BETWEEN ? AND ?
    GROUP BY category
    ORDER BY total_amount DESC
  ''', [branchId, branchId, startDate, endDate]);
  }

  /// Get daily profitability trends (Revenue vs COGS vs Expenses)
  Future<List<Map<String, dynamic>>> getProfitabilityTrends(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    // This is a complex join, better to do separate queries and merge in the service or use a UNION or temp table
    // For simplicity and clarity, we'll fetch them separately and return a merged structure

    final salesTrend = await db.rawQuery('''
    SELECT 
      DATE(created_at) as date,
      SUM(total) as revenue,
      (SELECT SUM(si.cost_price * si.quantity) FROM sale_items si JOIN sales s2 ON si.sale_id = s2.id WHERE DATE(s2.created_at) = DATE(s.created_at) AND (s2.branch_id = ? OR ? = 0) AND s2.deleted = 0) as cogs
    FROM sales s
    WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at BETWEEN ? AND ?
    GROUP BY DATE(created_at)
  ''', [branchId, branchId, branchId, branchId, startDate, endDate]);

    final expenseTrend = await db.rawQuery('''
    SELECT 
      DATE(date) as date,
      SUM(amount) as total_expenses
    FROM expenses
    WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND date BETWEEN ? AND ?
    GROUP BY DATE(date)
  ''', [branchId, branchId, startDate, endDate]);

    return salesTrend.map((sRow) {
      final date = sRow['date'];
      final eRow = expenseTrend.firstWhere((e) => e['date'] == date,
          orElse: () => {'total_expenses': 0.0});

      return {
        'date': date,
        'revenue': (sRow['revenue'] as num?)?.toDouble() ?? 0.0,
        'cogs': (sRow['cogs'] as num?)?.toDouble() ?? 0.0,
        'expenses': (eRow['total_expenses'] as num?)?.toDouble() ?? 0.0,
      };
    }).toList();
  }

  /// Get Inventory valuation (Retail vs Cost)
  Future<Map<String, dynamic>> getInventoryAudit(int branchId) async {
    final db = await database;

    final result = await db.rawQuery('''
      SELECT 
        SUM(CASE WHEN p.track_batches = 1 
                 THEN COALESCE(bs.batch_priced_retail, 0.0) + COALESCE(bs.batch_unpriced_retail_qty, 0.0) * p.price
                 ELSE p.stock * p.price
            END) as retail_value,
        SUM(CASE WHEN p.track_batches = 1 
                 THEN COALESCE(bs.batch_priced_cost, 0.0) + COALESCE(bs.batch_unpriced_cost_qty, 0.0) * COALESCE(p.cost_price, 0.0)
                 ELSE p.stock * COALESCE(p.cost_price, 0.0)
            END) as cost_value,
        COUNT(*) as product_count,
        SUM(CASE WHEN p.track_batches = 1 
                 THEN COALESCE(bs.batch_stock, 0.0)
                 ELSE p.stock 
            END) as total_units
      FROM products p
      LEFT JOIN (
        SELECT
          b.product_id,
          SUM(b.stock) as batch_stock,
          SUM(CASE WHEN b.selling_price IS NOT NULL THEN b.stock * b.selling_price ELSE 0.0 END) as batch_priced_retail,
          SUM(CASE WHEN b.selling_price IS NULL THEN b.stock ELSE 0.0 END) as batch_unpriced_retail_qty,
          SUM(CASE WHEN b.purchase_price IS NOT NULL THEN b.stock * b.purchase_price ELSE 0.0 END) as batch_priced_cost,
          SUM(CASE WHEN b.purchase_price IS NULL THEN b.stock ELSE 0.0 END) as batch_unpriced_cost_qty
        FROM product_batches b
        WHERE b.deleted = 0
        GROUP BY b.product_id
      ) bs ON bs.product_id = p.id
      WHERE (p.branch_id = ? OR ? = 0) AND p.deleted = 0
    ''', [branchId, branchId]);

    final data = Map<String, dynamic>.from(result.first);

    // Handle NULLs from SUM() on empty tables
    data['retail_value'] = (data['retail_value'] as num?)?.toDouble() ?? 0.0;
    data['cost_value'] = (data['cost_value'] as num?)?.toDouble() ?? 0.0;
    data['total_units'] = (data['total_units'] as num?)?.toInt() ?? 0;
    data['product_count'] = (data['product_count'] as num?)?.toInt() ?? 0;

    return data;
  }

  /// Get category-wise inventory breakdown (stock, valuation, margin)
  Future<List<Map<String, dynamic>>> getInventoryCategoryBreakdown(
      int branchId) async {
    final db = await database;
    final result = await db.rawQuery('''
      SELECT 
        COALESCE(NULLIF(p.category, ''), 'General') as category,
        COUNT(p.id) as product_count,
        SUM(CASE WHEN p.track_batches = 1 
                 THEN COALESCE(bs.batch_stock, 0.0)
                 ELSE p.stock 
            END) as total_units,
        SUM(CASE WHEN p.track_batches = 1 
                 THEN COALESCE(bs.batch_priced_retail, 0.0) + COALESCE(bs.batch_unpriced_retail_qty, 0.0) * p.price
                 ELSE p.stock * p.price
            END) as retail_value,
        SUM(CASE WHEN p.track_batches = 1 
                 THEN COALESCE(bs.batch_priced_cost, 0.0) + COALESCE(bs.batch_unpriced_cost_qty, 0.0) * COALESCE(p.cost_price, 0.0)
                 ELSE p.stock * COALESCE(p.cost_price, 0.0)
            END) as cost_value
      FROM products p
      LEFT JOIN (
        SELECT
          b.product_id,
          SUM(b.stock) as batch_stock,
          SUM(CASE WHEN b.selling_price IS NOT NULL THEN b.stock * b.selling_price ELSE 0.0 END) as batch_priced_retail,
          SUM(CASE WHEN b.selling_price IS NULL THEN b.stock ELSE 0.0 END) as batch_unpriced_retail_qty,
          SUM(CASE WHEN b.purchase_price IS NOT NULL THEN b.stock * b.purchase_price ELSE 0.0 END) as batch_priced_cost,
          SUM(CASE WHEN b.purchase_price IS NULL THEN b.stock ELSE 0.0 END) as batch_unpriced_cost_qty
        FROM product_batches b
        WHERE b.deleted = 0
        GROUP BY b.product_id
      ) bs ON bs.product_id = p.id
      WHERE (p.branch_id = ? OR ? = 0) AND p.deleted = 0
      GROUP BY category
      ORDER BY retail_value DESC
    ''', [branchId, branchId]);

    return result.map((row) {
      final map = Map<String, dynamic>.from(row);
      final retail = (map['retail_value'] as num?)?.toDouble() ?? 0.0;
      final cost = (map['cost_value'] as num?)?.toDouble() ?? 0.0;
      final totalUnits = (map['total_units'] as num?)?.toDouble() ?? 0.0;
      final productCount = (map['product_count'] as num?)?.toInt() ?? 0;
      final margin = retail - cost;
      final marginPct = retail > 0 ? (margin / retail) * 100 : 0.0;

      map['category'] = map['category'] as String;
      map['retail_value'] = retail;
      map['cost_value'] = cost;
      map['total_units'] = totalUnits;
      map['product_count'] = productCount;
      map['margin'] = margin;
      map['margin_percentage'] = marginPct;
      return map;
    }).toList();
  }

  /// Get comprehensive category intelligence combining inventory valuation, stock health, and sales performance.
  Future<List<Map<String, dynamic>>> getComprehensiveCategoryAnalytics(
    int branchId, {
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final db = await database;
    final now = DateTime.now();
    final start =
        (startDate ?? DateTime(now.year, now.month, 1)).toIso8601String();
    final end =
        (endDate ?? DateTime(now.year, now.month, now.day, 23, 59, 59, 999))
            .toIso8601String();

    // 1. Inventory & Health metrics per category (single-pass grouped LEFT JOIN)
    final invRows = await db.rawQuery('''
      SELECT
        category,
        COUNT(*) as product_count,
        SUM(eff_stock) as total_units,
        SUM(retail_val) as retail_value,
        SUM(cost_val) as cost_value,
        SUM(CASE WHEN eff_stock <= 0 THEN 1 ELSE 0 END) as out_of_stock_count,
        SUM(CASE WHEN eff_stock > 0 AND eff_stock <= min_stock THEN 1 ELSE 0 END) as low_stock_count,
        SUM(CASE WHEN eff_stock > min_stock THEN 1 ELSE 0 END) as healthy_stock_count
      FROM (
        SELECT
          COALESCE(NULLIF(p.category, ''), 'General') as category,
          p.min_stock,
          CASE WHEN p.track_batches = 1
               THEN COALESCE(bs.batch_stock, 0.0)
               ELSE p.stock
          END as eff_stock,
          CASE WHEN p.track_batches = 1
               THEN COALESCE(bs.batch_priced_retail, 0.0) + COALESCE(bs.batch_unpriced_retail_qty, 0.0) * p.price
               ELSE p.stock * p.price
          END as retail_val,
          CASE WHEN p.track_batches = 1
               THEN COALESCE(bs.batch_priced_cost, 0.0) + COALESCE(bs.batch_unpriced_cost_qty, 0.0) * COALESCE(p.cost_price, 0.0)
               ELSE p.stock * COALESCE(p.cost_price, 0.0)
          END as cost_val
        FROM products p
        LEFT JOIN (
          SELECT
            b.product_id,
            SUM(b.stock) as batch_stock,
            SUM(CASE WHEN b.selling_price IS NOT NULL THEN b.stock * b.selling_price ELSE 0.0 END) as batch_priced_retail,
            SUM(CASE WHEN b.selling_price IS NULL THEN b.stock ELSE 0.0 END) as batch_unpriced_retail_qty,
            SUM(CASE WHEN b.purchase_price IS NOT NULL THEN b.stock * b.purchase_price ELSE 0.0 END) as batch_priced_cost,
            SUM(CASE WHEN b.purchase_price IS NULL THEN b.stock ELSE 0.0 END) as batch_unpriced_cost_qty
          FROM product_batches b
          WHERE b.deleted = 0
          GROUP BY b.product_id
        ) bs ON bs.product_id = p.id
        WHERE (p.branch_id = ? OR ? = 0) AND p.deleted = 0
      )
      GROUP BY category
      ORDER BY retail_value DESC
    ''', [branchId, branchId]);

    // 2. Sales metrics per category in date range
    final salesRows = await db.rawQuery('''
      SELECT 
        COALESCE(NULLIF(p.category, ''), 'General') as category,
        COALESCE(SUM(si.total), 0.0) as sales_revenue,
        COALESCE(SUM(si.quantity), 0.0) as units_sold,
        COALESCE(SUM(si.total - (si.quantity * COALESCE(si.cost_price, p.cost_price, 0.0))), 0.0) as sales_profit
      FROM sale_items si
      JOIN products p ON si.product_id = p.id
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
      GROUP BY category
    ''', [branchId, branchId, start, end]);

    final salesMap = <String, Map<String, dynamic>>{};
    for (final r in salesRows) {
      final cat = r['category'] as String;
      salesMap[cat] = {
        'sales_revenue': (r['sales_revenue'] as num?)?.toDouble() ?? 0.0,
        'units_sold': (r['units_sold'] as num?)?.toDouble() ?? 0.0,
        'sales_profit': (r['sales_profit'] as num?)?.toDouble() ?? 0.0,
      };
    }

    // 3. Merge results
    return invRows.map((row) {
      final map = Map<String, dynamic>.from(row);
      final cat = map['category'] as String;
      final retail = (map['retail_value'] as num?)?.toDouble() ?? 0.0;
      final cost = (map['cost_value'] as num?)?.toDouble() ?? 0.0;
      final totalUnits = (map['total_units'] as num?)?.toDouble() ?? 0.0;
      final productCount = (map['product_count'] as num?)?.toInt() ?? 0;
      final healthy = (map['healthy_stock_count'] as num?)?.toInt() ?? 0;
      final low = (map['low_stock_count'] as num?)?.toInt() ?? 0;
      final out = (map['out_of_stock_count'] as num?)?.toInt() ?? 0;
      final margin = retail - cost;
      final marginPct = retail > 0 ? (margin / retail) * 100 : 0.0;

      final salesInfo = salesMap[cat];
      final salesRevenue =
          salesInfo != null ? (salesInfo['sales_revenue'] as double) : 0.0;
      final unitsSold =
          salesInfo != null ? (salesInfo['units_sold'] as double) : 0.0;
      final salesProfit =
          salesInfo != null ? (salesInfo['sales_profit'] as double) : 0.0;
      final realizedMarginPct =
          salesRevenue > 0 ? (salesProfit / salesRevenue) * 100 : 0.0;

      map['category'] = cat;
      map['retail_value'] = retail;
      map['cost_value'] = cost;
      map['total_units'] = totalUnits;
      map['product_count'] = productCount;
      map['margin'] = margin;
      map['margin_percentage'] = marginPct;
      map['healthy_stock_count'] = healthy;
      map['low_stock_count'] = low;
      map['out_of_stock_count'] = out;
      map['sales_revenue'] = salesRevenue;
      map['units_sold'] = unitsSold;
      map['sales_profit'] = salesProfit;
      map['realized_margin_percentage'] = realizedMarginPct;
      return map;
    }).toList();
  }

  /// Get products inside a specific category with stock health, valuation, and sales velocity
  Future<List<Map<String, dynamic>>> getCategoryProductsDetailed(
    int branchId,
    String category, {
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final db = await database;
    final now = DateTime.now();
    final start =
        (startDate ?? DateTime(now.year, now.month, 1)).toIso8601String();
    final end =
        (endDate ?? DateTime(now.year, now.month, now.day, 23, 59, 59, 999))
            .toIso8601String();

    final result = await db.rawQuery('''
      SELECT 
        p.id,
        p.name,
        p.name_sinhala,
        p.name_english,
        p.base_barcode,
        p.unit,
        p.price,
        COALESCE(p.cost_price, 0.0) as cost_price,
        p.min_stock,
        (CASE WHEN p.track_batches = 1 
              THEN COALESCE(bs.batch_stock, 0.0) 
              ELSE p.stock 
         END) as current_stock,
        COALESCE(ss.period_sales_qty, 0.0) as period_sales_qty,
        COALESCE(ss.period_sales_revenue, 0.0) as period_sales_revenue
      FROM products p
      LEFT JOIN (
        SELECT product_id, SUM(stock) AS batch_stock
        FROM product_batches
        WHERE deleted = 0
        GROUP BY product_id
      ) bs ON bs.product_id = p.id
      LEFT JOIN (
        SELECT
          si.product_id,
          SUM(si.quantity) AS period_sales_qty,
          SUM(si.total) AS period_sales_revenue
        FROM sale_items si
        JOIN sales s ON si.sale_id = s.id
        WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
        GROUP BY si.product_id
      ) ss ON ss.product_id = p.id
      WHERE (p.branch_id = ? OR ? = 0) 
        AND p.deleted = 0 
        AND (p.category = ? OR (? = 'General' AND (p.category IS NULL OR p.category = '')))
      ORDER BY (current_stock * p.price) DESC
    ''', [
      branchId,
      branchId,
      start,
      end,
      branchId,
      branchId,
      category,
      category
    ]);

    return result.map((row) {
      final map = Map<String, dynamic>.from(row);
      final stock = (map['current_stock'] as num?)?.toDouble() ?? 0.0;
      final price = (map['price'] as num?)?.toDouble() ?? 0.0;
      final cost = (map['cost_price'] as num?)?.toDouble() ?? 0.0;
      final minStock = (map['min_stock'] as num?)?.toDouble() ?? 10.0;
      final salesQty = (map['period_sales_qty'] as num?)?.toDouble() ?? 0.0;
      final salesRevenue =
          (map['period_sales_revenue'] as num?)?.toDouble() ?? 0.0;

      final retailVal = stock * price;
      final costVal = stock * cost;
      final profitMargin = retailVal - costVal;
      final marginPct = price > 0 ? ((price - cost) / price) * 100 : 0.0;

      String status = 'healthy';
      if (stock <= 0) {
        status = 'out';
      } else if (stock <= minStock) {
        status = 'low';
      }

      map['retail_valuation'] = retailVal;
      map['cost_valuation'] = costVal;
      map['profit_margin'] = profitMargin;
      map['margin_percentage'] = marginPct;
      map['period_sales_qty'] = salesQty;
      map['period_sales_revenue'] = salesRevenue;
      map['status'] = status;
      return map;
    }).toList();
  }

  /// Get dead / slow-moving stock analysis (products with stock but no sales in [daysThreshold] days)
  Future<List<Map<String, dynamic>>> getDeadStockAnalysis(int branchId,
      {int daysThreshold = 30}) async {
    final db = await database;
    final cutoffDate = DateTime.now()
        .subtract(Duration(days: daysThreshold))
        .toIso8601String();

    final result = await db.rawQuery('''
      SELECT
        id,
        name,
        name_sinhala,
        category,
        unit,
        price,
        cost_price,
        current_stock,
        last_sold_at,
        product_created_at
      FROM (
        SELECT 
          p.id,
          p.name,
          p.name_sinhala,
          COALESCE(NULLIF(p.category, ''), 'General') as category,
          p.unit,
          p.price,
          COALESCE(p.cost_price, 0.0) as cost_price,
          (CASE WHEN p.track_batches = 1 
                THEN COALESCE(bs.batch_stock, 0.0) 
                ELSE p.stock 
           END) as current_stock,
          ls.last_sold_at,
          p.created_at as product_created_at
        FROM products p
        LEFT JOIN (
          SELECT product_id, SUM(stock) AS batch_stock
          FROM product_batches
          WHERE deleted = 0
          GROUP BY product_id
        ) bs ON bs.product_id = p.id
        LEFT JOIN (
          SELECT si.product_id, MAX(s.created_at) AS last_sold_at
          FROM sale_items si
          JOIN sales s ON si.sale_id = s.id
          WHERE s.deleted = 0 AND (s.branch_id = ? OR ? = 0)
          GROUP BY si.product_id
        ) ls ON ls.product_id = p.id
        WHERE (p.branch_id = ? OR ? = 0) AND p.deleted = 0
      )
      WHERE current_stock > 0 AND (last_sold_at IS NULL OR last_sold_at < ?)
      ORDER BY (current_stock * CASE WHEN cost_price > 0 THEN cost_price ELSE price END) DESC
      LIMIT 100
    ''', [branchId, branchId, branchId, branchId, cutoffDate]);

    return result.map((row) {
      final map = Map<String, dynamic>.from(row);
      final stock = (map['current_stock'] as num?)?.toDouble() ?? 0.0;
      final cost = (map['cost_price'] as num?)?.toDouble() ?? 0.0;
      final price = (map['price'] as num?)?.toDouble() ?? 0.0;
      final effectiveCost = cost > 0 ? cost : price;
      map['current_stock'] = stock;
      map['cost_price'] = cost;
      map['price'] = price;
      map['locked_capital'] = stock * effectiveCost;
      return map;
    }).toList();
  }

  /// Get expiring / near-expiry stock risk within [daysAhead] days
  Future<List<Map<String, dynamic>>> getExpiringStockRisk(int branchId,
      {int daysAhead = 30}) async {
    final db = await database;
    final cutoffDate =
        DateTime.now().add(Duration(days: daysAhead)).toIso8601String();

    final result = await db.rawQuery('''
      SELECT 
        b.id as batch_id,
        b.product_id,
        p.name as product_name,
        p.name_sinhala,
        COALESCE(NULLIF(p.category, ''), 'General') as category,
        p.unit,
        b.batch_number,
        b.stock,
        b.expiry_date,
        COALESCE(b.purchase_price, p.cost_price, 0.0) as cost_price,
        p.price as selling_price
      FROM product_batches b
      JOIN products p ON b.product_id = p.id
      WHERE (p.branch_id = ? OR ? = 0) AND b.deleted = 0 AND b.stock > 0 
        AND b.expiry_date IS NOT NULL AND b.expiry_date <= ?
      ORDER BY b.expiry_date ASC
      LIMIT 50
    ''', [branchId, branchId, cutoffDate]);

    return result.map((row) {
      final map = Map<String, dynamic>.from(row);
      final stock = (map['stock'] as num?)?.toDouble() ?? 0.0;
      final cost = (map['cost_price'] as num?)?.toDouble() ?? 0.0;
      final price = (map['selling_price'] as num?)?.toDouble() ?? 0.0;
      final effectiveCost = cost > 0 ? cost : price;
      map['stock'] = stock;
      map['cost_price'] = cost;
      map['selling_price'] = price;
      map['at_risk_value'] = stock * effectiveCost;
      return map;
    }).toList();
  }

  /// Get top selling products
  Future<List<Map<String, dynamic>>> getTopSellingProducts(
      int limit, DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final result = await db.rawQuery('''
      SELECT 
        si.product_id,
        si.product_name,
        SUM(si.quantity) as total_qty,
        SUM(si.total) as total_sales,
        COALESCE(p.unit, 'pcs') as unit,
        COALESCE(p.type, 'product') as product_type,
        COALESCE(p.min_stock, 10.0) as min_stock,
        CASE WHEN COALESCE(p.track_batches, 0) = 1
          THEN COALESCE((SELECT SUM(b.stock) FROM product_batches b WHERE b.product_id = p.id AND b.deleted = 0), 0.0)
          ELSE COALESCE(p.stock, 0.0)
        END as current_stock
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      LEFT JOIN products p ON si.product_id = p.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
      GROUP BY si.product_id
      ORDER BY total_qty DESC
      LIMIT ?
    ''', [
      branchId,
      branchId,
      start.toIso8601String(),
      end.toIso8601String(),
      limit
    ]);

    return result.map((row) {
      final map = Map<String, dynamic>.from(row);
      final qty = (map['total_qty'] as num?)?.toDouble() ?? 0.0;
      map['total_qty'] = qty;
      map['total_quantity'] = qty;
      map['total_sales'] = (map['total_sales'] as num?)?.toDouble() ?? 0.0;
      map['totalSales'] = map['total_sales'];
      map['current_stock'] = (map['current_stock'] as num?)?.toDouble() ?? 0.0;
      map['min_stock'] = (map['min_stock'] as num?)?.toDouble() ?? 10.0;
      return map;
    }).toList();
  }

  /// Get high-value customers
  Future<List<Map<String, dynamic>>> getTopCustomers(
      int limit, DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final result = await db.rawQuery('''
      SELECT 
        customer_id,
        customer_name,
        COUNT(*) as visit_count,
        SUM(total) as total_spent
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND customer_id IS NOT NULL AND created_at BETWEEN ? AND ?
      GROUP BY customer_id
      ORDER BY total_spent DESC
      LIMIT ?
    ''', [
      branchId,
      branchId,
      start.toIso8601String(),
      end.toIso8601String(),
      limit
    ]);

    return result.map((row) {
      final map = Map<String, dynamic>.from(row);
      map['visit_count'] = (map['visit_count'] as num?)?.toInt() ?? 0;
      map['total_spent'] = (map['total_spent'] as num?)?.toDouble() ?? 0.0;
      return map;
    }).toList();
  }

  /// Get sales breakdown by category
  Future<List<Map<String, dynamic>>> getSalesByCategory(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final result = await db.rawQuery('''
      SELECT 
        p.category,
        SUM(si.total) as total_sales,
        SUM(si.quantity) as total_qty
      FROM sale_items si
      JOIN products p ON si.product_id = p.id
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
      GROUP BY p.category
      ORDER BY total_sales DESC
    ''', [branchId, branchId, start.toIso8601String(), end.toIso8601String()]);

    return result.map((row) {
      final map = Map<String, dynamic>.from(row);
      map['total_sales'] = (map['total_sales'] as num?)?.toDouble() ?? 0.0;
      map['total_qty'] = (map['total_qty'] as num?)?.toInt() ?? 0;
      return map;
    }).toList();
  }

  /// Get average sales velocity (units per day) for a product
  Future<double> getProductSalesVelocity(int productId, int branchId,
      {int days = 30}) async {
    final db = await database;
    final startDate =
        DateTime.now().subtract(Duration(days: days)).toIso8601String();

    final result = await db.rawQuery('''
      SELECT SUM(si.quantity) as total_qty
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE si.product_id = ? AND (s.branch_id = ? OR ? = 0) 
      AND s.deleted = 0 AND s.created_at >= ?
    ''', [productId, branchId, branchId, startDate]);

    final double totalQty =
        (result.first['total_qty'] as num?)?.toDouble() ?? 0.0;
    return totalQty / days;
  }

  /// Get average sales velocity (units per day) for all products in a branch in a single query
  Future<Map<int, double>> getAllProductsSalesVelocity(int branchId,
      {int days = 30}) async {
    final db = await database;
    final startDate =
        DateTime.now().subtract(Duration(days: days)).toIso8601String();

    final results = await db.rawQuery('''
      SELECT si.product_id, SUM(si.quantity) as total_qty
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at >= ?
      GROUP BY si.product_id
    ''', [branchId, branchId, startDate]);

    final Map<int, double> velocities = {};
    for (final row in results) {
      final productId = row['product_id'] as int?;
      if (productId != null) {
        final double totalQty = (row['total_qty'] as num?)?.toDouble() ?? 0.0;
        velocities[productId] = totalQty / days;
      }
    }
    return velocities;
  }

  /// Get comprehensive analytics for a single product (sales, profit, trends)
  Future<Map<String, dynamic>> getProductAnalytics(
      int productId, int branchId) async {
    final db = await database;

    // Overall stats (all time)
    final overallStats = await db.rawQuery('''
      SELECT 
        SUM(si.quantity) as total_qty,
        SUM(si.total) as total_revenue,
        SUM(si.total - (si.cost_price * si.quantity)) as total_profit,
        MAX(s.created_at) as last_sold
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE si.product_id = ? AND (s.branch_id = ? OR ? = 0) AND s.deleted = 0
    ''', [productId, branchId, branchId]);

    // Monthly sales (Last 6 months)
    final sixMonthsAgo =
        DateTime.now().subtract(const Duration(days: 180)).toIso8601String();
    final monthlySales = await db.rawQuery('''
      SELECT 
        strftime('%Y-%m', s.created_at) as month,
        SUM(si.quantity) as qty,
        SUM(si.total) as revenue
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE si.product_id = ? AND (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at >= ?
      GROUP BY strftime('%Y-%m', s.created_at)
      ORDER BY month ASC
    ''', [productId, branchId, branchId, sixMonthsAgo]);

    // Recent 10 sales
    final recentSales = await db.rawQuery('''
      SELECT 
        s.id as sale_id,
        s.bill_number as receipt_no,
        s.created_at as sale_date,
        si.quantity,
        si.total,
        si.unit_price,
        c.name as customer_name
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      LEFT JOIN customers c ON s.customer_id = c.id
      WHERE si.product_id = ? AND (s.branch_id = ? OR ? = 0) AND s.deleted = 0
      ORDER BY s.created_at DESC
      LIMIT 10
    ''', [productId, branchId, branchId]);

    return {
      'overall': overallStats.isNotEmpty ? overallStats.first : {},
      'monthly': monthlySales,
      'recent': recentSales,
    };
  }

  // ==================== EMPLOYEE OPERATIONS ====================

  // ==================== EMPLOYEE OPERATIONS ====================

  Future<int> insertEmployee(Employee employee) async {
    final db = await database;
    return await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'employees', {
        ...employee.toMap(),
        'created_at': DateTime.now().toIso8601String(),
      });
      await _addToSyncQueue('employees', id, 'INSERT', executor: txn);
      return id;
    });
  }

  // --- EXPENSES ---
  Future<int> insertExpense(Expense expense) async {
    final db = await database;
    return await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'expenses', expense.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
      await _addToSyncQueue('expenses', id, 'INSERT', executor: txn);
      return id;
    });
  }

  Future<void> updateExpense(Expense expense) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'expenses',
        expense.toMap(),
        where: 'id = ?',
        whereArgs: [expense.id],
      );
      await _addToSyncQueue('expenses', expense.id!, 'UPDATE', executor: txn);
    });
  }

  Future<void> deleteExpense(int id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'expenses',
        {'deleted': 1, 'synced': 0},
        where: 'id = ?',
        whereArgs: [id],
      );
      await _addToSyncQueue('expenses', id, 'DELETE', executor: txn);
    });
  }

  Future<List<Expense>> getAllExpenses(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'expenses',
      where: '(branch_id = ? OR ? = 0) AND deleted = 0',
      whereArgs: [branchId, branchId],
      orderBy: 'date DESC',
    );
    return List.generate(maps.length, (i) => Expense.fromMap(maps[i]));
  }

  Future<List<Expense>> getExpensesByDateRange(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'expenses',
      where:
          '(branch_id = ? OR ? = 0) AND deleted = 0 AND date BETWEEN ? AND ?',
      whereArgs: [
        branchId,
        branchId,
        start.toIso8601String(),
        end.toIso8601String()
      ],
      orderBy: 'date DESC',
    );
    return List.generate(maps.length, (i) => Expense.fromMap(maps[i]));
  }

  Future<List<Employee>> getAllEmployees(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('employees',
        where: '(branch_id = ? OR role = ?) AND deleted = 0',
        whereArgs: [branchId, 'owner'],
        orderBy: 'name ASC');
    return List.generate(maps.length, (i) => Employee.fromMap(maps[i]));
  }

  Future<void> ensureOwnerExists(int branchId) async {
    final db = await database;
    final String timestamp = DateTime.now().toIso8601String();

    // 1. Check if employee with ID 1 already exists
    final List<Map<String, dynamic>> idExists =
        await db.query('employees', where: 'id = ?', whereArgs: [1]);

    if (idExists.isNotEmpty) {
      final currentOwner = idExists.first;
      // If the owner is marked as deleted or inactive, restore them.
      if (currentOwner['deleted'] == 1 || currentOwner['status'] != 'active') {
        debugPrint(
            '🛡️ Safety Check: Owner exists with ID 1 but is deleted or inactive. Updating...');
        await db.update(
            'employees',
            {
              'deleted': 0,
              'status': 'active',
              'role': 'owner',
            },
            where: 'id = ?',
            whereArgs: [1]);
      }
    } else {
      final List<Map<String, dynamic>> maps = await db.query('employees',
          where: 'role = ? AND branch_id = ?', whereArgs: ['owner', branchId]);

      if (maps.isEmpty) {
        debugPrint(
            '🛡️ Safety Check: No owner found for branch $branchId. Seeding default...');
        await db.transaction((txn) async {
          // Prevent Foreign Key constraints from failing if the branch was wiped
          final branchCheck = await txn.query('branches',
              columns: ['id'], where: 'id = ?', whereArgs: [branchId]);
          if (branchCheck.isEmpty) {
            debugPrint(
                'Branch $branchId missing. Creating dummy branch to satisfy foreign key constraints.');
            await txn.insert(
                'branches',
                {
                  'id': branchId,
                  'name': 'Main Branch',
                  'is_active': 1,
                  'created_at': timestamp,
                  'updated_at': timestamp,
                  'synced': 0,
                  'deleted': 0,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore);
          }

          await _insertWithId(txn, 'employees', {
            'id': 1, // Traditional ID for the primary owner
            'branch_id': branchId,
            'name': 'Shop Owner',
            'pin': Employee.hashPin('1234'),
            'role': 'owner',
            'status': 'active',
            'created_at': timestamp,
            'updated_at': timestamp,
            'synced': 0,
            'deleted': 0,
          });

          // Register with sync queue so it pushes to cloud if missing there too
          await _addToSyncQueue('employees', 1, 'INSERT', executor: txn);
        });
      }
    }

    // 2. Seed a default cashier/staff profile ONLY if no staff record has ever been created
    // (including soft-deleted ones, so deleting a staff member does not resurrect Cashier 1).
    final List<Map<String, dynamic>> staffExists = await db.query(
      'employees',
      where: 'role != ?',
      whereArgs: ['owner'],
      limit: 1,
    );

    if (staffExists.isEmpty) {
      debugPrint(
          '🛡️ Safety Check: No staff/cashier found for branch $branchId. Seeding default Cashier 1...');
      await db.transaction((txn) async {
        final branchCheck = await txn.query('branches',
            columns: ['id'], where: 'id = ?', whereArgs: [branchId]);
        if (branchCheck.isEmpty) {
          await txn.insert(
              'branches',
              {
                'id': branchId,
                'name': 'Main Branch',
                'is_active': 1,
                'created_at': timestamp,
                'updated_at': timestamp,
                'synced': 0,
                'deleted': 0,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore);
        }

        await _insertWithId(
            txn,
            'employees',
            {
              'id': 2,
              'branch_id': branchId,
              'name': 'Cashier 1',
              'pin': Employee.hashPin('1234'),
              'role': 'staff',
              'status': 'active',
              'created_at': timestamp,
              'updated_at': timestamp,
              'synced': 0,
              'deleted': 0,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);

        await _addToSyncQueue('employees', 2, 'INSERT', executor: txn);
      });
    }
  }

  Future<Employee?> getEmployeeByPin(String pin, int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'employees',
      where: 'pin = ? AND branch_id = ? AND status = ? AND deleted = 0',
      whereArgs: [pin, branchId, 'active'],
    );
    if (maps.isEmpty) return null;
    return Employee.fromMap(maps.first);
  }

  Future<Employee?> getEmployeeById(int id) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'employees',
      where: 'id = ? AND status = ? AND deleted = 0',
      whereArgs: [id, 'active'],
    );
    if (maps.isEmpty) return null;
    return Employee.fromMap(maps.first);
  }

  Future<void> updateEmployee(Employee employee) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'employees',
        employee.toMap(),
        where: 'id = ?',
        whereArgs: [employee.id],
      );
      await _addToSyncQueue('employees', employee.id!, 'UPDATE', executor: txn);
    });
  }

  Future<void> deleteEmployee(int id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'employees',
        {
          'deleted': 1,
          'status': 'inactive',
          'synced': 0,
          'updated_at': DateTime.now().toIso8601String()
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await _addToSyncQueue('employees', id, 'DELETE', executor: txn);
    });
  }

  // ==================== SHIFT OPERATIONS ====================

  Future<void> clockInEmployee(int employeeId) async {
    final db = await database;
    await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'employee_shifts', {
        'employee_id': employeeId,
        'clock_in': DateTime.now().toIso8601String(),
        'created_at': DateTime.now().toIso8601String(),
        'synced': 0,
      });
      await _addToSyncQueue('employee_shifts', id, 'INSERT', executor: txn);
    });
  }

  Future<void> clockOutEmployee(int employeeId) async {
    final db = await database;
    await db.transaction((txn) async {
      // Find open shift
      final shifts = await txn.query(
        'employee_shifts',
        where: 'employee_id = ? AND clock_out IS NULL',
        whereArgs: [employeeId],
        orderBy: 'clock_in DESC',
        limit: 1,
      );

      if (shifts.isNotEmpty) {
        final shiftId = shifts.first['id'] as int;
        await txn.update(
          'employee_shifts',
          {
            'clock_out': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [shiftId],
        );
        await _addToSyncQueue('employee_shifts', shiftId, 'UPDATE',
            executor: txn);
      }
    });
  }

  Future<List<Map<String, dynamic>>> getEmployeePerformance(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    return await db.rawQuery('''
      SELECT 
        e.id as employee_id,
        e.name as employee_name,
        COUNT(s.id) as bills_count,
        COALESCE(SUM(s.total), 0) as total_sales,
        (
          SELECT COALESCE(SUM(
            (JULIANDAY(clock_out) - JULIANDAY(clock_in)) * 24
          ), 0)
          FROM employee_shifts 
          WHERE employee_id = e.id 
          AND clock_in BETWEEN ? AND ?
        ) as hours_worked
      FROM employees e
      LEFT JOIN sales s ON s.employee_id = e.id AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
      WHERE (e.branch_id = ? OR ? = 0) AND e.deleted = 0
      GROUP BY e.id
    ''', [startDate, endDate, startDate, endDate, branchId, branchId]);
  }

  /// Returns sales grouped by hour-of-day and day-of-week for a heatmap.
  /// day_of_week: 0=Sunday, 1=Monday … 6=Saturday
  /// hour: 0–23
  Future<List<Map<String, dynamic>>> getPeakHoursSalesData(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();
    return await db.rawQuery('''
      SELECT 
        CAST(strftime('%w', created_at) AS INTEGER) as day_of_week,
        CAST(strftime('%H', created_at) AS INTEGER) as hour,
        COUNT(id) as bill_count,
        COALESCE(SUM(total), 0.0) as total_sales
      FROM sales
      WHERE deleted = 0
        AND created_at BETWEEN ? AND ?
        AND (branch_id = ? OR ? = 0)
      GROUP BY day_of_week, hour
      ORDER BY day_of_week, hour
    ''', [startDate, endDate, branchId, branchId]);
  }

  // ==================== SYNC OPERATIONS ====================

  Future<void> _addToSyncQueue(String tableName, int recordId, String operation,
      {DatabaseExecutor? executor}) async {
    final exec = executor ?? await database;
    try {
      await exec.insert('sync_queue', {
        'table_name': tableName,
        'record_id': recordId,
        'operation': operation,
        'created_at': DateTime.now().toIso8601String(),
        'synced': 0,
      });
    } catch (e) {
      debugPrint("Error adding to sync queue: $e");
    }
  }

  Future<List<Map<String, dynamic>>> getUnsyncedOperations() async {
    final db = await database;
    return await db.query(
      'sync_queue',
      where: 'synced = ?',
      whereArgs: [0],
      orderBy: 'created_at ASC',
    );
  }

  Future<void> markOperationSynced(int id) async {
    final db = await database;
    await db.update(
      'sync_queue',
      {'synced': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> purgeSyncedOperations({int keepDays = 7}) async {
    final db = await database;
    try {
      final cutoff =
          DateTime.now().subtract(Duration(days: keepDays)).toIso8601String();
      final count = await db.delete(
        'sync_queue',
        where: 'synced = 1 AND created_at < ?',
        whereArgs: [cutoff],
      );
      if (count > 0) {
        debugPrint('🧹 Purged $count old synced operations from sync_queue.');
      }
    } catch (e) {
      debugPrint('Error purging synced operations: $e');
    }
  }

  // ==================== RESTORE OPERATIONS ====================

  Future<bool> isDatabaseEmpty() async {
    final db = await database;
    final productCount = Sqflite.firstIntValue(await db
            .rawQuery('SELECT COUNT(*) FROM products WHERE deleted = 0')) ??
        0;
    final salesCount = Sqflite.firstIntValue(await db
            .rawQuery('SELECT COUNT(*) FROM sales WHERE deleted = 0')) ??
        0;
    return productCount == 0 && salesCount == 0;
  }

  Future<List<String>> getTableColumns(
      String tableName, DatabaseExecutor db) async {
    if (_tableColumnsCache.containsKey(tableName)) {
      return _tableColumnsCache[tableName]!;
    }
    try {
      final List<Map<String, dynamic>> results =
          await db.rawQuery('PRAGMA table_info($tableName)');
      final columns = results.map((row) => row['name'] as String).toList();
      _tableColumnsCache[tableName] = columns;
      return columns;
    } catch (e) {
      debugPrint('Error fetching columns for $tableName: $e');
      return [];
    }
  }

  /// Ensures all expected columns exist across core tables, adding any missing columns.
  /// This self-healing mechanism prevents runtime SQLite errors if a migration was skipped
  /// or if new columns were added to models.
  static Future<void> _ensureSchemaIntegrity(Database db) async {
    final expectedColumns = <String, Map<String, String>>{
      'products': {
        'type': "TEXT DEFAULT 'product'",
        'image_url': 'TEXT',
        'supplier_id': 'INTEGER REFERENCES suppliers(id)',
        'unit': "TEXT DEFAULT 'pcs'",
        'track_batches': 'INTEGER DEFAULT 0',
        'branch_id': 'INTEGER NOT NULL DEFAULT 1',
        'name_sinhala': 'TEXT',
        'name_english': 'TEXT',
        'search_aliases': 'TEXT',
        'normalized_terms': 'TEXT',
        'allow_loose': 'INTEGER DEFAULT 1',
        'allow_pack': 'INTEGER DEFAULT 0',
        'pack_price': 'REAL',
        'pack_cost_price': 'REAL',
        'pack_size': 'REAL DEFAULT 1.0',
        'pack_unit': "TEXT DEFAULT 'pack'",
        'pack_size_unit': "TEXT DEFAULT 'kg'",
        'tax_status': "TEXT DEFAULT 'exempt'",
        'custom_tax_rate': 'REAL',
      },
      'employees': {
        'staff_id': 'TEXT',
        'must_change_password': 'INTEGER DEFAULT 0',
        'last_device_id': 'TEXT',
        'skill_service_ids': 'TEXT',
        'status': "TEXT DEFAULT 'active'",
        'permissions': 'TEXT',
        'branch_id': 'INTEGER NOT NULL DEFAULT 1',
      },
      'purchases': {
        'employee_id': 'INTEGER',
        'branch_id': 'INTEGER NOT NULL DEFAULT 1',
      },
      'sales': {
        'service_charge': 'REAL DEFAULT 0.0',
        'cashier_name': 'TEXT',
        'appointment_id': 'INTEGER',
        'custom_order_id': 'INTEGER',
        'server_timestamp': 'TEXT',
        'branch_id': 'INTEGER NOT NULL DEFAULT 1',
        'taxable_amount': 'REAL DEFAULT 0.0',
        'tax_exempt_amount': 'REAL DEFAULT 0.0',
        'tax_zero_rated_amount': 'REAL DEFAULT 0.0',
        'is_vat_enabled': 'INTEGER DEFAULT 0',
        'vat_rate': 'REAL DEFAULT 0.0',
        'pricing_type': "TEXT DEFAULT 'inclusive'",
        'invoice_type': "TEXT DEFAULT 'normal'",
        'customer_tin': 'TEXT',
        'customer_vat_number': 'TEXT',
      },
      'sale_items': {
        'item_type': "TEXT DEFAULT 'product'",
        'service_id': 'INTEGER',
        'cost_price': 'REAL DEFAULT 0.0',
        'discount': 'REAL DEFAULT 0.0',
        'sold_unit': "TEXT DEFAULT 'pcs'",
        'sold_quantity': 'REAL',
        'selling_mode': "TEXT DEFAULT 'standard'",
        'pack_size': 'REAL',
        'tax_status': "TEXT DEFAULT 'exempt'",
        'tax_rate': 'REAL DEFAULT 0.0',
        'tax_amount': 'REAL DEFAULT 0.0',
        'taxable_amount': 'REAL DEFAULT 0.0',
      },
      'price_history': {
        'product_id': 'INTEGER NOT NULL',
        'branch_id': 'INTEGER NOT NULL DEFAULT 1',
        'old_price': 'REAL NOT NULL',
        'new_price': 'REAL NOT NULL',
        'old_cost_price': 'REAL',
        'new_cost_price': 'REAL',
        'old_unit': 'TEXT',
        'new_unit': 'TEXT',
        'reason': 'TEXT',
        'changed_by': 'TEXT',
        'created_at': 'TEXT NOT NULL',
        'synced': 'INTEGER DEFAULT 0',
        'deleted': 'INTEGER DEFAULT 0',
      },
      'suppliers': {
        'notes': 'TEXT',
        'provided_items': 'TEXT',
        'branch_id': 'INTEGER NOT NULL DEFAULT 1',
      },
      'branches': {
        'operating_hours': 'TEXT',
        'bill_prefix': 'TEXT',
        'inventory_source_branch_id': 'INTEGER',
      },
      'product_batches': {
        'branch_id': 'INTEGER NOT NULL DEFAULT 1',
        'selling_price': 'REAL',
        'discount_value': 'REAL DEFAULT 0.0',
        'discount_type': "TEXT DEFAULT 'fixed'",
      },
      'purchase_items': {
        'received_quantity': 'REAL',
        'selling_price': 'REAL',
        'barcode': 'TEXT',
        'production_date': 'TEXT',
      },
    };

    // 1. Ensure all expected tables exist (Self-healing table creation)
    final requiredTableSchemas = <String, String>{
      'price_history': '''
        CREATE TABLE IF NOT EXISTS price_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          product_id INTEGER NOT NULL,
          branch_id INTEGER NOT NULL DEFAULT 1,
          old_price REAL NOT NULL,
          new_price REAL NOT NULL,
          old_cost_price REAL,
          new_cost_price REAL,
          old_unit TEXT,
          new_unit TEXT,
          reason TEXT,
          changed_by TEXT,
          created_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE
        )
      ''',
      'package_items': '''
        CREATE TABLE IF NOT EXISTS package_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          package_id INTEGER NOT NULL,
          product_id INTEGER NOT NULL,
          quantity REAL NOT NULL,
          created_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (package_id) REFERENCES products(id) ON DELETE CASCADE,
          FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE
        )
      ''',
      'services': '''
        CREATE TABLE IF NOT EXISTS services (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          branch_id INTEGER NOT NULL DEFAULT 1,
          name TEXT NOT NULL,
          price REAL NOT NULL,
          duration_minutes INTEGER NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )
      ''',
      'appointments': '''
        CREATE TABLE IF NOT EXISTS appointments (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          branch_id INTEGER NOT NULL DEFAULT 1,
          customer_id INTEGER,
          customer_name TEXT,
          customer_phone TEXT,
          start_time TEXT NOT NULL,
          end_time TEXT NOT NULL,
          service_id INTEGER,
          staff_id INTEGER,
          status TEXT NOT NULL DEFAULT 'scheduled',
          notes TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )
      ''',
      'staff_availability': '''
        CREATE TABLE IF NOT EXISTS staff_availability (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          staff_id INTEGER NOT NULL,
          day_of_week INTEGER NOT NULL,
          start_time TEXT NOT NULL,
          end_time TEXT NOT NULL,
          is_working INTEGER DEFAULT 1,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )
      ''',
      'custom_orders': '''
        CREATE TABLE IF NOT EXISTS custom_orders (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          branch_id INTEGER NOT NULL DEFAULT 1,
          customer_id INTEGER,
          customer_name TEXT NOT NULL,
          customer_phone TEXT,
          total_amount REAL NOT NULL,
          advance_paid REAL DEFAULT 0.0,
          status TEXT NOT NULL DEFAULT 'pending',
          due_date TEXT,
          notes TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (branch_id) REFERENCES branches(id),
          FOREIGN KEY (customer_id) REFERENCES customers(id)
        )
      ''',
      'custom_order_items': '''
        CREATE TABLE IF NOT EXISTS custom_order_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          order_id INTEGER NOT NULL,
          description TEXT NOT NULL,
          quantity REAL NOT NULL,
          unit_price REAL NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0,
          FOREIGN KEY (order_id) REFERENCES custom_orders(id) ON DELETE CASCADE
        )
      ''',
      'discounts': '''
        CREATE TABLE IF NOT EXISTS discounts (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          branch_id INTEGER NOT NULL DEFAULT 1,
          name TEXT NOT NULL,
          type TEXT NOT NULL,
          value REAL NOT NULL,
          scope TEXT NOT NULL,
          product_ids TEXT,
          category_ids TEXT,
          min_spend REAL,
          max_discount REAL,
          start_date TEXT NOT NULL,
          end_date TEXT NOT NULL,
          is_active INTEGER DEFAULT 1,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          synced INTEGER DEFAULT 0,
          deleted INTEGER DEFAULT 0
        )
      ''',
    };

    for (final tableEntry in requiredTableSchemas.entries) {
      try {
        final tableCheck = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
          [tableEntry.key],
        );
        if (tableCheck.isEmpty) {
          debugPrint(
              '🔧 Self-healing schema: Creating missing table \${tableEntry.key}');
          await db.execute(tableEntry.value);
        }
      } catch (e) {
        debugPrint('⚠️ Error self-healing table \${tableEntry.key}: $e');
      }
    }

    for (final entry in expectedColumns.entries) {
      final table = entry.key;
      final columns = entry.value;

      try {
        final tableCheck = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
          [table],
        );
        if (tableCheck.isEmpty) continue;

        final List<Map<String, dynamic>> results =
            await db.rawQuery('PRAGMA table_info($table)');
        final existingCols =
            results.map((row) => row['name'] as String).toSet();

        for (final colEntry in columns.entries) {
          final colName = colEntry.key;
          final colDef = colEntry.value;
          if (!existingCols.contains(colName)) {
            debugPrint(
                '🔧 Self-healing schema: Adding missing column $table.$colName ($colDef)');
            try {
              await db
                  .execute('ALTER TABLE $table ADD COLUMN $colName $colDef');
            } catch (e) {
              debugPrint('⚠️ Error adding column $table.$colName: $e');
            }
          }
        }
      } catch (e) {
        debugPrint('⚠️ Error checking schema integrity for $table: $e');
      }
    }
    _tableColumnsCache.clear();
  }

  /// RESTORE: Insert a record from cloud without triggering sync queue
  Future<void> restoreRecord(String table, Map<String, dynamic> data,
      {DatabaseExecutor? executor}) async {
    final db = executor ?? await database;

    // Special handling for tables with child data if needed
    // In Firestore, Sales and Purchases are uploaded WITH items.
    // We need to extract them and save to separate local tables.

    if (table == 'sales' && data.containsKey('items')) {
      final List<dynamic> items = data['items'];
      final Map<String, dynamic> saleMap = Map<String, dynamic>.from(data)
        ..remove('items');

      Future<void> executeBlock(DatabaseExecutor exec) async {
        await _insertWithId(exec, table, saleMap,
            conflictAlgorithm: ConflictAlgorithm.replace);

        // Clean existing local items to prevent duplicates on multiple pulls
        await exec.delete('sale_items',
            where: 'sale_id = ?', whereArgs: [saleMap['id']]);

        if (items.isNotEmpty) {
          final batch =
              exec is Transaction ? exec.batch() : (exec as Database).batch();
          for (var item in items) {
            final itemMap = Map<String, dynamic>.from(item);
            itemMap.remove('id');
            var mutableData = _sanitizeData(itemMap);
            batch.insert('sale_items', mutableData,
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
          await batch.commit(noResult: true);
        }
      }

      if (db is Transaction) {
        await executeBlock(db);
      } else {
        await (db as Database).transaction((txn) async {
          await executeBlock(txn);
        });
      }
      return;
    }

    if (table == 'purchases' && data.containsKey('items')) {
      final List<dynamic> items = data['items'];
      final Map<String, dynamic> purchaseMap = Map<String, dynamic>.from(data)
        ..remove('items');

      Future<void> executeBlock(DatabaseExecutor exec) async {
        await _insertWithId(exec, table, purchaseMap,
            conflictAlgorithm: ConflictAlgorithm.replace);

        await exec.delete('purchase_items',
            where: 'purchase_id = ?', whereArgs: [purchaseMap['id']]);

        if (items.isNotEmpty) {
          final batch =
              exec is Transaction ? exec.batch() : (exec as Database).batch();
          for (var item in items) {
            final itemMap = Map<String, dynamic>.from(item);
            itemMap.remove('id');
            var mutableData = _sanitizeData(itemMap);
            batch.insert('purchase_items', mutableData,
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
          await batch.commit(noResult: true);
        }
      }

      if (db is Transaction) {
        await executeBlock(db);
      } else {
        await (db as Database).transaction((txn) async {
          await executeBlock(txn);
        });
      }
      return;
    }

    if (table == 'sales_returns' && data.containsKey('items')) {
      final List<dynamic> items = data['items'];
      final Map<String, dynamic> returnMap = Map<String, dynamic>.from(data)
        ..remove('items');

      Future<void> executeBlock(DatabaseExecutor exec) async {
        await _insertWithId(exec, table, returnMap,
            conflictAlgorithm: ConflictAlgorithm.replace);

        await exec.delete('sales_return_items',
            where: 'return_id = ?', whereArgs: [returnMap['id']]);

        if (items.isNotEmpty) {
          final batch =
              exec is Transaction ? exec.batch() : (exec as Database).batch();
          for (var item in items) {
            final itemMap = Map<String, dynamic>.from(item);
            itemMap.remove('id');
            var mutableData = _sanitizeData(itemMap);
            batch.insert('sales_return_items', mutableData,
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
          await batch.commit(noResult: true);
        }
      }

      if (db is Transaction) {
        await executeBlock(db);
      } else {
        await (db as Database).transaction((txn) async {
          await executeBlock(txn);
        });
      }
      return;
    }

    // PREVENT OVERWRITING LOCAL DELETIONS & RESOLVE LAST-WRITE-WINS CONFLICTS:
    final incomingDeleted = data['deleted'];
    if (incomingDeleted == null ||
        incomingDeleted == 0 ||
        incomingDeleted == false) {
      final existing = await db.query(
        table,
        columns: ['deleted', 'synced', 'updated_at'],
        where: 'id = ?',
        whereArgs: [data['id']],
      );
      if (existing.isNotEmpty) {
        if (existing.first['deleted'] == 1) {
          debugPrint(
              'Skipping restore for $table:${data['id']} because it is already deleted locally.');
          return;
        }

        // LAST-WRITE-WINS: If local is unsynced, check if its updated_at is newer
        if (existing.first['synced'] == 0) {
          final localUpdatedAtStr = existing.first['updated_at'] as String?;
          final incomingUpdatedAtStr = data['updated_at'] as String?;

          if (localUpdatedAtStr != null && incomingUpdatedAtStr != null) {
            final localDate = DateTime.tryParse(localUpdatedAtStr);
            final incomingDate = DateTime.tryParse(incomingUpdatedAtStr);

            if (localDate != null &&
                incomingDate != null &&
                localDate.isAfter(incomingDate)) {
              debugPrint(
                  'LAST-WRITE-WINS: Skipping restore for $table:${data['id']} because local edit ($localDate) is newer than incoming ($incomingDate).');
              return;
            }
          }
        }
      }
    }

    // Standard insert/update with sanitization
    Map<String, dynamic> sanitizedData = Map<String, dynamic>.from(data);

    // Convert all Firestore Timestamps to ISO8601 Strings for local SQLite storage and model compatibility
    sanitizedData.keys.toList().forEach((key) {
      final value = sanitizedData[key];
      if (value != null) {
        if (value.runtimeType.toString() == 'Timestamp') {
          try {
            sanitizedData[key] = (value as dynamic).toDate().toIso8601String();
          } catch (e) {
            debugPrint('Error converting Timestamp for key $key: $e');
          }
        } else if (value is bool) {
          sanitizedData[key] = value ? 1 : 0;
        }
      }
    });

    // Remove server_timestamp for tables that don't support it (only 'sales' has it)
    if (table != 'sales') {
      sanitizedData.remove('server_timestamp');
    }

    if (table == 'employees') {
      sanitizedData.remove('is_active');
      final preservedDeleted = sanitizedData['deleted'];
      final preservedSynced = sanitizedData['synced'];
      try {
        final employee = Employee.fromMap(sanitizedData);
        sanitizedData = employee.toMap();
        if (preservedDeleted != null) {
          sanitizedData['deleted'] = preservedDeleted;
        }
        if (preservedSynced != null) {
          sanitizedData['synced'] = preservedSynced;
        }
      } catch (e) {
        debugPrint('Error sanitizing employee record: $e');
      }
    }

    // DELTA STOCK PROTECTION on Pull:
    // If we are pulling a product or batch from the cloud and the local row has
    // un-pushed changes (synced = 0), preserve the local stock value.
    // Overwriting it with the cloud value would undo offline sales that haven't
    // been pushed yet — creating phantom stock that was already sold.
    if (table == 'products' || table == 'product_batches') {
      final recordId = sanitizedData['id'];
      if (recordId != null) {
        final existing = await db.query(
          table,
          columns: ['synced', 'stock'],
          where: 'id = ?',
          whereArgs: [recordId],
        );
        if (existing.isNotEmpty && existing.first['synced'] == 0) {
          // Keep the local stock value — don't let the pull overwrite it.
          final localStock = existing.first['stock'];
          if (localStock != null) {
            sanitizedData['stock'] = localStock;
            debugPrint(
              'DELTA STOCK PROTECT: Preserving local stock ($localStock) for $table:$recordId '
              '— local has unsynced changes, not overwriting with cloud stock (${data['stock']}).',
            );
          }
        }
      }
    }

    // Filter out any keys that do not exist as columns in the target SQLite table
    final columns = await getTableColumns(table, db);
    sanitizedData.removeWhere((key, value) => !columns.contains(key));

    // Safety check: ensure branch_id exists to prevent FOREIGN KEY constraint failures
    if (sanitizedData.containsKey('branch_id')) {
      final branchId = sanitizedData['branch_id'];
      if (branchId != null) {
        final res = await db.query('branches',
            columns: ['id'], where: 'id = ?', whereArgs: [branchId]);
        if (res.isEmpty) {
          debugPrint(
              'Branch $branchId missing. Creating dummy branch to satisfy foreign key constraints.');
          final String timestamp = DateTime.now().toIso8601String();
          await db.insert(
              'branches',
              {
                'id': branchId,
                'name': 'Branch $branchId',
                'is_active': 1,
                'created_at': timestamp,
                'updated_at': timestamp,
                'synced': 0,
                'deleted': 0,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
    }

    try {
      await _insertWithId(db, table, sanitizedData,
          conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (e) {
      debugPrint('Error restoring record to $table: $e');
      // If it's a constraint failure (like a missing foreign key branch_id), we safely drop this orphaned record
      // and allow the rest of the sync transaction to proceed successfully.
      return;
    }

    // Incrementally build secondary indexes (barcode_lookup) during cloud data restorations
    if (table == 'products') {
      final String? barcode = sanitizedData['base_barcode'] as String?;
      if (barcode != null && barcode.isNotEmpty) {
        await _safeSetBarcodeLookup(
            db, barcode, sanitizedData['id'] as int, null);
      }
    } else if (table == 'product_batches') {
      final String? barcode = sanitizedData['barcode'] as String?;
      final int? productId = sanitizedData['product_id'] as int?;
      if (barcode != null && barcode.isNotEmpty && productId != null) {
        await _safeSetBarcodeLookup(
            db, barcode, productId, sanitizedData['id'] as int);
      }
    }
  }

  Future<int> getTableRecordCount(String table) async {
    final db = await database;
    try {
      final count = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM $table WHERE deleted = 0'));
      return count ?? 0;
    } catch (e) {
      debugPrint("Error getting count for $table: $e");
      return 0;
    }
  }

  // --- STOCK HISTORY ---

  Future<void> adjustStock({
    required int productId,
    required int branchId,
    required double quantityChange,
    required String notes,
    int? employeeId,
    String type = 'adjustment',
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      // 1. Update product stock
      await txn.rawUpdate(
        'UPDATE products SET stock = stock + ?, updated_at = ?, synced = 0 WHERE id = ?',
        [quantityChange, DateTime.now().toIso8601String(), productId],
      );
      await _addToSyncQueue('products', productId, 'UPDATE', executor: txn);

      // 2. Log History
      final historyId = await _insertWithId(txn, 'stock_history', {
        'branch_id': branchId,
        'product_id': productId,
        'quantity_change': quantityChange,
        'type': type,
        'notes': notes,
        'employee_id': employeeId,
        'created_at': DateTime.now().toIso8601String(),
      });
      await _addToSyncQueue('stock_history', historyId, 'INSERT',
          executor: txn);
    });
  }

  /// Batch reconcile physical stock counts with system stock.
  /// Each item in adjustments contains:
  /// - 'productId': int
  /// - 'physicalStock': double
  /// - 'systemStock': double
  /// - 'variance': double (physical - system)
  /// - 'notes': String?
  Future<void> reconcileStockAudit({
    required int branchId,
    required List<Map<String, dynamic>> adjustments,
    int? employeeId,
  }) async {
    if (adjustments.isEmpty) return;
    final db = await database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      for (final adj in adjustments) {
        final productId = adj['productId'] as int;
        final physicalStock = (adj['physicalStock'] as num).toDouble();
        final variance = (adj['variance'] as num).toDouble();
        final notes =
            adj['notes'] as String? ?? 'Physical Stock Audit Reconciliation';

        // 1. Set the product stock directly to physical stock
        await txn.rawUpdate(
          'UPDATE products SET stock = ?, updated_at = ?, synced = 0 WHERE id = ?',
          [physicalStock, now, productId],
        );
        await _addToSyncQueue('products', productId, 'UPDATE', executor: txn);

        // 2. Log to stock_history with type 'audit'
        final historyId = await _insertWithId(txn, 'stock_history', {
          'branch_id': branchId,
          'product_id': productId,
          'quantity_change': variance,
          'type': 'audit',
          'notes': notes,
          'employee_id': employeeId,
          'created_at': now,
        });
        await _addToSyncQueue('stock_history', historyId, 'INSERT',
            executor: txn);
      }
    });
  }

  Future<void> writeOffBatchStock({
    required int productId,
    required int batchId,
    required int branchId,
    required double quantity,
    required String reason,
    String? notes,
    int? employeeId,
  }) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      // 1. Deduct from batch scope (guarded against negative stock)
      final updatedBatchRows = await txn.rawUpdate(
        'UPDATE product_batches SET stock = stock - ?, updated_at = ?, synced = 0 WHERE id = ? AND stock >= ?',
        [quantity, now, batchId, quantity - 0.0001],
      );
      if (updatedBatchRows == 0) {
        throw StateError('Insufficient batch stock for wastage ($quantity)');
      }
      await _addToSyncQueue('product_batches', batchId, 'UPDATE',
          executor: txn);

      // 2. Recalculate product scope from batches (fallback guarded deduction if non-batch)
      final updatedProdRows = await txn.rawUpdate(
        'UPDATE products SET stock = stock - ?, updated_at = ?, synced = 0 WHERE id = ? AND stock >= ?',
        [quantity, now, productId, quantity - 0.0001],
      );
      if (updatedProdRows == 0) {
        throw StateError('Insufficient product stock for wastage ($quantity)');
      }
      await _addToSyncQueue('products', productId, 'UPDATE', executor: txn);

      final typeDesc = 'wastage_$reason'; // e.g., wastage_expired

      // 3. Log to stock_history
      final historyId = await _insertWithId(txn, 'stock_history', {
        'branch_id': branchId,
        'product_id': productId,
        'quantity_change': -quantity,
        'type': typeDesc,
        'notes': notes,
        'employee_id': employeeId,
        'created_at': now,
      });
      await _addToSyncQueue('stock_history', historyId, 'INSERT',
          executor: txn);

      // 4. Log to batch_stock_history
      final batchHistoryId = await _insertWithId(txn, 'batch_stock_history', {
        'branch_id': branchId,
        'batch_id': batchId,
        'product_id': productId,
        'quantity_change': -quantity,
        'type': typeDesc,
        'notes': notes,
        'employee_id': employeeId,
        'created_at': now,
      });
      // batch_stock_history runs via separate sync pulls or ignores queue depending on setup.
      // Ensuring it's queued if it's supposed to sync:
      await _addToSyncQueue('batch_stock_history', batchHistoryId, 'INSERT',
          executor: txn);
    });
  }

  /// Records a Distributor/Supplier Return or Internal Expired/Damaged Write-Off atomically.
  ///
  /// - Validates positive quantity and sufficient stock (on the batch if [batchId]
  ///   is supplied, otherwise on the product).
  /// - Deducts batch and product stock (or recalculates product stock from batches).
  /// - When [isSupplierReturn] is true and [settlementType] == `'credit_note'` with
  ///   a valid [supplierId], decrements `suppliers.total_pending` atomically.
  /// - Logs both `stock_history` and `batch_stock_history` (when batch-scoped)
  ///   and queues all mutated rows for `sync_queue`.
  Future<void> recordSupplierReturnOrWastage({
    required int productId,
    int? batchId,
    required int branchId,
    required double quantity,
    required String reason, // 'expired', 'damaged', 'spoiled', 'unsold'
    required bool isSupplierReturn,
    int? supplierId,
    String settlementType = 'credit_note', // 'credit_note' | 'cash_refund' | 'replacement'
    double? unitCost,
    String? notes,
    int? employeeId,
  }) async {
    if (quantity <= 0) {
      throw ArgumentError('Quantity must be greater than zero');
    }

    final db = await database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      final prodRows = await txn.query(
        'products',
        where: 'id = ?',
        whereArgs: [productId],
        limit: 1,
      );
      if (prodRows.isEmpty) {
        throw StateError('Product $productId not found');
      }
      final product = prodRows.first;
      final resolvedUnitCost =
          unitCost ?? (product['cost_price'] as num?)?.toDouble() ?? 0.0;

      if (batchId != null) {
        final batchRows = await txn.query(
          'product_batches',
          where: 'id = ? AND product_id = ?',
          whereArgs: [batchId, productId],
          limit: 1,
        );
        if (batchRows.isEmpty) {
          throw StateError('Batch $batchId not found for product $productId');
        }
        final batchStock = (batchRows.first['stock'] as num?)?.toDouble() ?? 0.0;
        if (quantity > batchStock + 0.0001) {
          throw StateError(
            'Cannot process $quantity units: batch only has $batchStock in stock',
          );
        }

        await txn.rawUpdate(
          'UPDATE product_batches SET stock = stock - ?, updated_at = ?, synced = 0 WHERE id = ?',
          [quantity, now, batchId],
        );
        await _addToSyncQueue('product_batches', batchId, 'UPDATE', executor: txn);

        // Recalculate product total stock from active batches
        await txn.rawUpdate('''
          UPDATE products
          SET stock = COALESCE((
            SELECT SUM(stock) FROM product_batches WHERE product_id = ? AND deleted = 0
          ), 0.0),
          updated_at = ?,
          synced = 0
          WHERE id = ?
        ''', [productId, now, productId]);
      } else {
        final currentStock = (product['stock'] as num?)?.toDouble() ?? 0.0;
        if (quantity > currentStock + 0.0001) {
          throw StateError(
            'Cannot process $quantity units: product only has $currentStock in stock',
          );
        }
        await txn.rawUpdate(
          'UPDATE products SET stock = stock - ?, updated_at = ?, synced = 0 WHERE id = ?',
          [quantity, now, productId],
        );
      }
      await _addToSyncQueue('products', productId, 'UPDATE', executor: txn);

      String? supplierName;
      if (isSupplierReturn && supplierId != null) {
        final supRows = await txn.query(
          'suppliers',
          where: 'id = ?',
          whereArgs: [supplierId],
          limit: 1,
        );
        if (supRows.isNotEmpty) {
          supplierName = supRows.first['name'] as String?;
          if (settlementType == 'credit_note') {
            final returnCostValue = resolvedUnitCost * quantity;
            await txn.rawUpdate(
              'UPDATE suppliers SET total_pending = MAX(0.0, COALESCE(total_pending, 0.0) - ?), updated_at = ?, synced = 0 WHERE id = ?',
              [returnCostValue, now, supplierId],
            );
            await _addToSyncQueue('suppliers', supplierId, 'UPDATE', executor: txn);
          }
        }
      }

      final typeDesc = isSupplierReturn ? 'supplier_return' : 'wastage_$reason';
      final noteSummary = isSupplierReturn
          ? 'Write-off: Returned to Supplier ($reason, $settlementType${supplierName != null ? " — $supplierName" : ""})${notes != null && notes.trim().isNotEmpty ? ": ${notes.trim()}" : ""}'
          : 'Wastage ($reason)${notes != null && notes.trim().isNotEmpty ? ": ${notes.trim()}" : ""}';

      final historyId = await _insertWithId(txn, 'stock_history', {
        'branch_id': branchId,
        'product_id': productId,
        'quantity_change': -quantity,
        'type': typeDesc,
        'reference_id': isSupplierReturn ? supplierId : batchId,
        'notes': noteSummary,
        'employee_id': employeeId,
        'created_at': now,
      });
      await _addToSyncQueue('stock_history', historyId, 'INSERT', executor: txn);

      if (batchId != null) {
        final batchHistoryId = await _insertWithId(txn, 'batch_stock_history', {
          'branch_id': branchId,
          'batch_id': batchId,
          'product_id': productId,
          'quantity_change': -quantity,
          'type': typeDesc,
          'reference_id': isSupplierReturn ? supplierId : null,
          'notes': noteSummary,
          'employee_id': employeeId,
          'created_at': now,
        });
        await _addToSyncQueue('batch_stock_history', batchHistoryId, 'INSERT',
            executor: txn);
      }
    });
  }

  Future<List<StockHistory>> getProductStockHistory(int productId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'stock_history',
      where: 'product_id = ?',
      whereArgs: [productId],
      orderBy: 'created_at DESC',
    );
    return List.generate(maps.length, (i) => StockHistory.fromMap(maps[i]));
  }

  // Close database
  Future<void> close() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
    _initDbFuture = null;
  }

  // ==================== DISCOUNT OPERATIONS ====================

  Future<int> insertDiscount(Discount discount) async {
    final db = await database;
    return await db.transaction((txn) async {
      final id = await _insertWithId(txn, 'discounts', discount.toMap());
      await _addToSyncQueue('discounts', id, 'INSERT', executor: txn);
      return id;
    });
  }

  Future<List<Discount>> getAllDiscounts(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'discounts',
      where: 'branch_id = ? AND deleted = 0',
      whereArgs: [branchId],
      orderBy: 'created_at DESC',
    );
    return List.generate(maps.length, (i) => Discount.fromMap(maps[i]));
  }

  Future<Discount?> getActiveDiscountForProduct(
      int productId, int branchId) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();

    // Check for product-specific active discounts or clearance
    final List<Map<String, dynamic>> maps = await db.query(
      'discounts',
      where:
          'branch_id = ? AND product_id = ? AND is_active = 1 AND deleted = 0 AND '
          '(is_clearance = 1 OR (start_date <= ? AND end_date >= ?))',
      whereArgs: [branchId, productId, now, now],
      orderBy:
          'discount_value DESC', // Apply the highest discount if multiples exist
      limit: 1,
    );

    if (maps.isEmpty) return null;
    return Discount.fromMap(maps.first);
  }

  Future<int> updateDiscount(Discount discount) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'discounts',
        discount.toMap(),
        where: 'id = ?',
        whereArgs: [discount.id],
      );
      if (discount.id != null) {
        await _addToSyncQueue('discounts', discount.id!, 'UPDATE',
            executor: txn);
      }
      return count;
    });
  }

  Future<int> deleteDiscount(int id) async {
    final db = await database;
    return await db.transaction((txn) async {
      final count = await txn.update(
        'discounts',
        {
          'deleted': 1,
          'updated_at': DateTime.now().toIso8601String(),
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await _addToSyncQueue('discounts', id, 'DELETE', executor: txn);
      return count;
    });
  }

  // ==========================================
  // APPOINTMENTS CRUD
  // ==========================================

  Future<int> insertAppointment(Appointment appointment) async {
    final db = await database;
    final id = await _insertWithId(db, 'appointments', appointment.toMap());
    await _addToSyncQueue('appointments', id, 'INSERT');
    return id;
  }

  Future<void> updateAppointment(Appointment appointment) async {
    final db = await database;
    await db.update(
      'appointments',
      appointment.toMap(),
      where: 'id = ?',
      whereArgs: [appointment.id],
    );
    await _addToSyncQueue('appointments', appointment.id!, 'UPDATE');
  }

  Future<void> deleteAppointment(int id) async {
    final db = await database;
    await db.update(
      'appointments',
      {
        'deleted': 1,
        'synced': 0,
        'updated_at': DateTime.now().toIso8601String()
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    await _addToSyncQueue('appointments', id, 'UPDATE');
  }

  Future<List<Appointment>> getAppointments(
      {int? branchId, DateTime? startDate, DateTime? endDate}) async {
    final db = await database;
    String where = 'deleted = 0';
    List<dynamic> whereArgs = [];

    if (branchId != null) {
      where += ' AND branch_id = ?';
      whereArgs.add(branchId);
    }

    if (startDate != null) {
      where += ' AND scheduled_start >= ?';
      whereArgs.add(startDate.toIso8601String());
    }

    if (endDate != null) {
      where += ' AND scheduled_start <= ?';
      whereArgs.add(endDate.toIso8601String());
    }

    final List<Map<String, dynamic>> maps = await db.query(
      'appointments',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'scheduled_start ASC',
    );
    return List.generate(maps.length, (i) => Appointment.fromMap(maps[i]));
  }

  Future<List<Appointment>> getAppointmentsByEmployee(int employeeId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'appointments',
      where: 'deleted = 0 AND employee_id = ?',
      whereArgs: [employeeId],
      orderBy: 'scheduled_start ASC',
    );
    return List.generate(maps.length, (i) => Appointment.fromMap(maps[i]));
  }

  // ==========================================
  // STAFF AVAILABILITY CRUD
  // ==========================================

  Future<int> insertStaffAvailability(StaffAvailability availability) async {
    final db = await database;
    final id =
        await _insertWithId(db, 'staff_availability', availability.toMap());
    await _addToSyncQueue('staff_availability', id, 'INSERT');
    return id;
  }

  Future<void> updateStaffAvailability(StaffAvailability availability) async {
    final db = await database;
    await db.update(
      'staff_availability',
      availability.toMap(),
      where: 'id = ?',
      whereArgs: [availability.id],
    );
    await _addToSyncQueue('staff_availability', availability.id!, 'UPDATE');
  }

  Future<List<StaffAvailability>> getStaffAvailability(int employeeId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'staff_availability',
      where: 'deleted = 0 AND employee_id = ?',
      whereArgs: [employeeId],
    );
    return List.generate(
        maps.length, (i) => StaffAvailability.fromMap(maps[i]));
  }

  // --- CUSTOM ORDERS ---

  Future<int> insertCustomOrder(
      CustomOrder order, List<CustomOrderItem> items) async {
    final db = await database;
    int orderId = 0;
    await db.transaction((txn) async {
      orderId = await txn.insert('custom_orders', order.toMap());
      for (var item in items) {
        final itemMap = item.copyWith(orderId: orderId).toMap();
        await txn.insert('custom_order_items', itemMap);
      }
    });
    return orderId;
  }

  Future<List<CustomOrder>> getCustomOrders(int branchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'custom_orders',
      where: 'branch_id = ? AND deleted = 0',
      whereArgs: [branchId],
      orderBy: 'due_date ASC',
    );
    return maps.map((e) => CustomOrder.fromMap(e)).toList();
  }

  Future<List<CustomOrderItem>> getCustomOrderItems(int orderId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'custom_order_items',
      where: 'order_id = ? AND deleted = 0',
      whereArgs: [orderId],
    );
    return maps.map((e) => CustomOrderItem.fromMap(e)).toList();
  }

  Future<void> updateCustomOrderStatus(int orderId, String status) async {
    final db = await database;
    await db.update(
      'custom_orders',
      {
        'status': status,
        'updated_at': DateTime.now().toIso8601String(),
        'synced': 0
      },
      where: 'id = ?',
      whereArgs: [orderId],
    );
  }

  Future<void> updateCustomOrderDepositPaid(
      int orderId, int depositPaid) async {
    final db = await database;
    await db.update(
      'custom_orders',
      {
        'deposit_paid': depositPaid,
        'updated_at': DateTime.now().toIso8601String(),
        'synced': 0
      },
      where: 'id = ?',
      whereArgs: [orderId],
    );
  }

  Future<void> deleteCustomOrder(int id) async {
    final db = await database;
    await db.update(
      'custom_orders',
      {
        'deleted': 1,
        'updated_at': DateTime.now().toIso8601String(),
        'synced': 0
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Unified chronological activity timeline across sales, purchases/GRNs,
  /// stock & batch movements, distributor returns, wastage, customer returns,
  /// expenses, and customer credit payments with SQL-level pagination, filtering,
  /// and search.
  Future<List<Map<String, dynamic>>> getActivityTimeline({
    int branchId = 1,
    int limit = 30,
    int offset = 0,
    bool ascending = false,
    String filter = 'all',
    String searchQuery = '',
  }) async {
    final db = await database;
    final orderDir = ascending ? 'ASC' : 'DESC';
    final trimmedQuery = searchQuery.trim().toLowerCase();
    final hasSearch = trimmedQuery.isNotEmpty;
    final branchLimit = limit + offset;

    final includeAll = filter == 'all' ||
        (filter != 'sale' &&
            filter != 'purchase' &&
            filter != 'expense' &&
            filter != 'customer_payment' &&
            filter != 'stock_all' &&
            filter != 'returns');

    final unionBranches = <String>[];
    final args = <dynamic>[];

    void addBranch(String selectSql, String timeCol, List<dynamic> branchArgs) {
      if (hasSearch) {
        unionBranches.add(selectSql);
        args.addAll(branchArgs);
      } else {
        unionBranches.add(
            'SELECT * FROM ($selectSql ORDER BY $timeCol $orderDir LIMIT ?)');
        args.addAll(branchArgs);
        args.add(branchLimit);
      }
    }

    if (includeAll || filter == 'sale') {
      addBranch('''
        SELECT
          'sale' AS event_type,
          s.created_at AS event_time,
          ('Sale ' || s.bill_number) AS title,
          (UPPER(COALESCE(s.payment_method, 'cash')) ||
            CASE WHEN s.customer_name IS NOT NULL AND s.customer_name != ''
              THEN ' • ' || s.customer_name ELSE '' END ||
            CASE WHEN s.cashier_name IS NOT NULL AND s.cashier_name != ''
              THEN ' • By ' || s.cashier_name ELSE '' END
          ) AS subtitle,
          s.total AS amount,
          s.bill_number AS ref_code
        FROM sales s
        WHERE s.deleted = 0 AND (s.branch_id = ? OR ? = 0)
      ''', 's.created_at', [branchId, branchId]);
    }

    if (includeAll || filter == 'purchase') {
      addBranch('''
        SELECT
          'purchase' AS event_type,
          pu.date AS event_time,
          ('Purchase / GRN #' || pu.id || ' (' || UPPER(pu.status) || ')') AS title,
          COALESCE(sup.name, COALESCE(pu.notes, 'Supplier Purchase')) AS subtitle,
          pu.total_amount AS amount,
          '' AS ref_code
        FROM purchases pu
        LEFT JOIN suppliers sup ON pu.supplier_id = sup.id
        WHERE pu.deleted = 0 AND (pu.branch_id = ? OR ? = 0)
      ''', 'pu.date', [branchId, branchId]);
    }

    if (includeAll || filter == 'stock_all' || filter == 'returns') {
      final typeFilter = filter == 'returns'
          ? "AND (sh.type = 'supplier_return' OR sh.type = 'wastage_returned to supplier' OR sh.type LIKE 'wastage_%')"
          : '';
      addBranch('''
        SELECT
          CASE
            WHEN sh.type = 'supplier_return' OR sh.type = 'wastage_returned to supplier'
              THEN 'supplier_return'
            WHEN sh.type LIKE 'wastage_%' THEN 'wastage'
            ELSE 'stock'
          END AS event_type,
          sh.created_at AS event_time,
          (p.name || ' (' || CASE WHEN sh.quantity_change > 0 THEN '+' ELSE '' END || sh.quantity_change || ')') AS title,
          COALESCE(sh.notes, sh.type) AS subtitle,
          0.0 AS amount,
          '' AS ref_code
        FROM stock_history sh
        JOIN products p ON sh.product_id = p.id
        WHERE (sh.branch_id = ? OR ? = 0) $typeFilter
      ''', 'sh.created_at', [branchId, branchId]);
    }

    if (includeAll || filter == 'stock_all') {
      addBranch('''
        SELECT
          'stock' AS event_type,
          bsh.created_at AS event_time,
          (p.name || ' • Batch ' || COALESCE(pb.batch_number, '#' || bsh.batch_id) ||
            ' (' || CASE WHEN bsh.quantity_change > 0 THEN '+' ELSE '' END || bsh.quantity_change || ')') AS title,
          COALESCE(bsh.notes, bsh.type) AS subtitle,
          0.0 AS amount,
          '' AS ref_code
        FROM batch_stock_history bsh
        JOIN products p ON bsh.product_id = p.id
        LEFT JOIN product_batches pb ON bsh.batch_id = pb.id
        WHERE (bsh.branch_id = ? OR ? = 0)
      ''', 'bsh.created_at', [branchId, branchId]);

      addBranch('''
        SELECT
          'stock' AS event_type,
          ph.created_at AS event_time,
          (p.name || ' • මිල වෙනස: Rs. ' || printf('%.2f', ph.old_price) || ' → Rs. ' || printf('%.2f', ph.new_price)) AS title,
          COALESCE(ph.reason, 'Price update') AS subtitle,
          0.0 AS amount,
          '' AS ref_code
        FROM price_history ph
        JOIN products p ON ph.product_id = p.id
        WHERE ph.deleted = 0 AND (ph.branch_id = ? OR ? = 0)
      ''', 'ph.created_at', [branchId, branchId]);
    }

    if (includeAll || filter == 'returns') {
      addBranch('''
        SELECT
          'customer_return' AS event_type,
          sr.return_date AS event_time,
          ('Customer Return #' || sr.id) AS title,
          COALESCE(sr.reason, sr.refund_type) AS subtitle,
          sr.refund_amount AS amount,
          '' AS ref_code
        FROM sales_returns sr
        WHERE (sr.branch_id = ? OR ? = 0)
      ''', 'sr.return_date', [branchId, branchId]);
    }

    if (includeAll || filter == 'expense') {
      addBranch('''
        SELECT
          'expense' AS event_type,
          e.created_at AS event_time,
          ('Expense: ' || e.category) AS title,
          COALESCE(e.note, '') AS subtitle,
          e.amount AS amount,
          '' AS ref_code
        FROM expenses e
        WHERE e.deleted = 0 AND (e.branch_id = ? OR ? = 0)
      ''', 'e.created_at', [branchId, branchId]);
    }

    if (includeAll || filter == 'customer_payment') {
      addBranch('''
        SELECT
          'customer_payment' AS event_type,
          cp.payment_date AS event_time,
          (CASE WHEN cp.amount < 0 THEN ('Manual Debt Added: ' || c.name) ELSE ('Credit Payment: ' || c.name) END) AS title,
          COALESCE(cp.note, CASE WHEN cp.amount < 0 THEN 'Manual credit debt recorded' ELSE 'Customer payment received' END) AS subtitle,
          ABS(cp.amount) AS amount,
          '' AS ref_code
        FROM customer_payments cp
        JOIN customers c ON cp.customer_id = c.id
        WHERE (c.branch_id = ? OR ? = 0)
      ''', 'cp.payment_date', [branchId, branchId]);
    }

    final whereClauses = <String>[];
    if (hasSearch) {
      whereClauses.add(
          '(LOWER(title) LIKE ? OR LOWER(subtitle) LIKE ? OR LOWER(ref_code) LIKE ?)');
      final pattern = '%$trimmedQuery%';
      args.add(pattern);
      args.add(pattern);
      args.add(pattern);
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';

    args.add(limit);
    args.add(offset);

    final unionSql = unionBranches.join('\n\n        UNION ALL\n\n');

    return await db.rawQuery('''
      SELECT * FROM (
        $unionSql
      ) timeline_events
      $whereSql
      ORDER BY event_time $orderDir, title $orderDir
      LIMIT ? OFFSET ?
    ''', args);
  }

  /// Updates `min_stock` for all active products in the given branch (or all
  /// branches if [branchId] == 0) inside a single transaction and enqueues sync.
  Future<int> applyMinStockToAllProducts(
    double minStock, {
    int branchId = 1,
  }) async {
    if (minStock < 0) {
      throw ArgumentError('Minimum stock cannot be negative');
    }
    final db = await database;
    final now = DateTime.now().toIso8601String();
    return await db.transaction((txn) async {
      final whereClause = branchId == 0
          ? "deleted = 0 AND type = 'product'"
          : "deleted = 0 AND type = 'product' AND branch_id = ?";
      final whereArgs = branchId == 0 ? <dynamic>[] : <dynamic>[branchId];

      final rows = await txn.query(
        'products',
        columns: ['id'],
        where: whereClause,
        whereArgs: whereArgs,
      );
      if (rows.isEmpty) return 0;

      await txn.update(
        'products',
        {
          'min_stock': minStock,
          'updated_at': now,
          'synced': 0,
        },
        where: whereClause,
        whereArgs: whereArgs,
      );

      for (final row in rows) {
        final id = row['id'] as int;
        await _addToSyncQueue('products', id, 'UPDATE', executor: txn);
      }
      return rows.length;
    });
  }

  /// Payment method mix + credit collections for any reporting period.
  Future<Map<String, dynamic>> getPaymentBreakdown(
      DateTime start, DateTime end, int branchId) async {
    final db = await database;
    final startDate = start.toIso8601String();
    final endDate = end.toIso8601String();

    final rows = await db.rawQuery('''
      SELECT
        LOWER(COALESCE(payment_method, 'cash')) as method,
        COALESCE(SUM(total), 0.0) as total_amount,
        COUNT(*) as bill_count
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at BETWEEN ? AND ?
      GROUP BY LOWER(COALESCE(payment_method, 'cash'))
    ''', [branchId, branchId, startDate, endDate]);

    double cash = 0, card = 0, credit = 0, other = 0;
    int billCount = 0;
    for (final r in rows) {
      final m = (r['method'] as String?) ?? 'cash';
      final amt = (r['total_amount'] as num?)?.toDouble() ?? 0.0;
      final cnt = (r['bill_count'] as num?)?.toInt() ?? 0;
      billCount += cnt;
      if (m == 'cash') {
        cash += amt;
      } else if (m == 'card') {
        card += amt;
      } else if (m == 'credit') {
        credit += amt;
      } else {
        other += amt;
      }
    }

    final colRes = await db.rawQuery('''
      SELECT COALESCE(SUM(cp.amount), 0.0) as collected
      FROM customer_payments cp
      JOIN customers c ON cp.customer_id = c.id
      WHERE c.deleted = 0 AND cp.amount > 0 AND (c.branch_id = ? OR ? = 0) AND cp.payment_date BETWEEN ? AND ?
    ''', [branchId, branchId, startDate, endDate]);
    final double collections =
        (colRes.first['collected'] as num?)?.toDouble() ?? 0.0;

    return {
      'cash': cash,
      'card': card,
      'credit': credit,
      'other': other,
      'total': cash + card + credit + other,
      'bill_count': billCount,
      'collections': collections,
    };
  }

  /// Actionable shopkeeper snapshot for Desktop Dashboard:
  /// today's drawer cash estimate, expenses, customer receivables, supplier payables,
  /// low/out-of-stock counts, and complete 7-day daily sales bars.
  Future<Map<String, dynamic>> getShopDashboardPulse(int branchId) async {
    final db = await database;
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
    final todayStartIso = todayStart.toIso8601String();
    final todayEndIso = todayEnd.toIso8601String();

    final payMix = await getPaymentBreakdown(todayStart, todayEnd, branchId);

    final expRes = await db.rawQuery('''
      SELECT COALESCE(SUM(amount), 0.0) as total_expenses
      FROM expenses
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND date BETWEEN ? AND ?
    ''', [branchId, branchId, todayStartIso, todayEndIso]);
    final double todayExpenses =
        (expRes.first['total_expenses'] as num?)?.toDouble() ?? 0.0;

    final refRes = await db.rawQuery('''
      SELECT COALESCE(SUM(refund_amount), 0.0) as total_refunds
      FROM sales_returns
      WHERE (branch_id = ? OR ? = 0) AND return_date BETWEEN ? AND ?
    ''', [branchId, branchId, todayStartIso, todayEndIso]);
    final double todayRefunds =
        (refRes.first['total_refunds'] as num?)?.toDouble() ?? 0.0;

    final custRes = await db.rawQuery('''
      SELECT COALESCE(SUM(total_debt), 0.0) as total_due, COUNT(*) as cnt
      FROM customers
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND total_debt > 0
    ''', [branchId, branchId]);
    final double customerCreditDue =
        (custRes.first['total_due'] as num?)?.toDouble() ?? 0.0;
    final int customerCreditCount = (custRes.first['cnt'] as num?)?.toInt() ?? 0;

    final supRes = await db.rawQuery('''
      SELECT COALESCE(SUM(total_pending), 0.0) as total_due, COUNT(*) as cnt
      FROM suppliers
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND total_pending > 0
    ''', [branchId, branchId]);
    final double supplierPendingDue =
        (supRes.first['total_due'] as num?)?.toDouble() ?? 0.0;
    final int supplierPendingCount = (supRes.first['cnt'] as num?)?.toInt() ?? 0;

    final stockAlertRes = await db.rawQuery('''
      SELECT
        SUM(CASE WHEN eff_stock <= 0 THEN 1 ELSE 0 END) as out_count,
        SUM(CASE WHEN eff_stock > 0 AND eff_stock < min_stock THEN 1 ELSE 0 END) as low_count
      FROM (
        SELECT
          p.min_stock,
          CASE WHEN COALESCE(p.track_batches, 0) = 1
            THEN COALESCE(bs.batch_stock, 0.0)
            ELSE COALESCE(p.stock, 0.0)
          END as eff_stock
        FROM products p
        LEFT JOIN (
          SELECT product_id, SUM(stock) AS batch_stock
          FROM product_batches
          WHERE deleted = 0
          GROUP BY product_id
        ) bs ON bs.product_id = p.id
        WHERE (p.branch_id = ? OR ? = 0) AND p.deleted = 0 AND p.type = 'product'
      )
    ''', [branchId, branchId]);
    final int outOfStockCount =
        (stockAlertRes.first['out_count'] as num?)?.toInt() ?? 0;
    final int lowStockCount =
        (stockAlertRes.first['low_count'] as num?)?.toInt() ?? 0;

    // Last 7 days daily sales (filled across all 7 days)
    final sevenDaysStart = todayStart.subtract(const Duration(days: 6));
    final dailyRows = await getDailySalesForPeriod(sevenDaysStart, todayEnd, branchId);
    final byDate = <String, Map<String, dynamic>>{};
    for (final r in dailyRows) {
      final d = r['date'] as String?;
      if (d != null) byDate[d] = r;
    }
    final last7Days = <Map<String, dynamic>>[];
    for (int i = 0; i < 7; i++) {
      final d = sevenDaysStart.add(Duration(days: i));
      final key =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final match = byDate[key];
      last7Days.add({
        'date': key,
        'revenue': (match?['revenue'] as num?)?.toDouble() ?? 0.0,
        'count': (match?['count'] as num?)?.toInt() ?? 0,
      });
    }

    final double cashSales = (payMix['cash'] as num?)?.toDouble() ?? 0.0;
    final double collections = (payMix['collections'] as num?)?.toDouble() ?? 0.0;
    final double estimatedDrawerCash =
        cashSales + collections - todayExpenses - todayRefunds;

    return {
      'today_cash_sales': cashSales,
      'today_card_sales': (payMix['card'] as num?)?.toDouble() ?? 0.0,
      'today_credit_sales': (payMix['credit'] as num?)?.toDouble() ?? 0.0,
      'today_credit_collected': collections,
      'today_expenses': todayExpenses,
      'today_refunds': todayRefunds,
      'estimated_drawer_cash': estimatedDrawerCash,
      'customer_credit_due': customerCreditDue,
      'customer_credit_count': customerCreditCount,
      'supplier_pending_due': supplierPendingDue,
      'supplier_pending_count': supplierPendingCount,
      'low_stock_count': lowStockCount,
      'out_of_stock_count': outOfStockCount,
      'last_7_days': last7Days,
    };
  }

  /// Imports a batch of historical or external sales invoices from CSV rows.
  ///
  /// Each entry in [bills] expects:
  /// - `'sale'`: [Sale]
  /// - `'items'`: `List<Map<String, dynamic>>` where each item map contains
  ///   `'item'` ([SaleItem]), plus optional `'barcode'` and `'skuName'` for
  ///   fallback product matching.
  ///
  /// When [deductStock] is false (default for historical migrations), inventory
  /// quantities are preserved untouched. When true, stock is atomically deducted
  /// with `stock >= qty` guards (or FEFO batches for batch-tracked items).
  Future<Map<String, dynamic>> importSalesCsvBatch({
    required List<Map<String, dynamic>> bills,
    int branchId = 1,
    bool skipDuplicateBillNumbers = true,
    bool deductStock = false,
    bool updateCustomerDebt = false,
  }) async {
    final db = await database;
    int importedBills = 0;
    int importedItems = 0;
    int skippedBills = 0;
    int unmatchedProducts = 0;
    int failedBills = 0;
    final List<String> errors = [];

    for (final entry in bills) {
      final Sale rawSale = entry['sale'] as Sale;
      final List<Map<String, dynamic>> itemEntries =
          (entry['items'] as List<dynamic>).cast<Map<String, dynamic>>();

      try {
        await db.transaction((txn) async {
          final nowIso = DateTime.now().toIso8601String();
          String effectiveBillNumber = rawSale.billNumber.trim();
          if (effectiveBillNumber.isEmpty) {
            effectiveBillNumber =
                'CSV-${DateTime.now().millisecondsSinceEpoch}';
          }

          // Check duplicate bill_number globally because bill_number is UNIQUE.
          final existingBill = await txn.query(
            'sales',
            columns: ['id'],
            where: 'bill_number = ?',
            whereArgs: [effectiveBillNumber],
            limit: 1,
          );

          if (existingBill.isNotEmpty) {
            if (skipDuplicateBillNumbers) {
              skippedBills++;
              return;
            }
            int suffix = 2;
            String candidate = '$effectiveBillNumber-DUP$suffix';
            while ((await txn.query(
              'sales',
              columns: ['id'],
              where: 'bill_number = ?',
              whereArgs: [candidate],
              limit: 1,
            ))
                .isNotEmpty) {
              suffix++;
              candidate = '$effectiveBillNumber-DUP$suffix';
            }
            effectiveBillNumber = candidate;
          }

          // Optional customer match by phone when customerId is absent.
          int? resolvedCustomerId = rawSale.customerId;
          if (resolvedCustomerId == null &&
              rawSale.customerPhone != null &&
              rawSale.customerPhone!.trim().isNotEmpty) {
            final cleanPhone = rawSale.customerPhone!.trim();
            final custMatch = await txn.query(
              'customers',
              columns: ['id'],
              where: 'branch_id = ? AND deleted = 0 AND phone = ?',
              whereArgs: [branchId, cleanPhone],
              limit: 1,
            );
            if (custMatch.isNotEmpty) {
              resolvedCustomerId = custMatch.first['id'] as int?;
            }
          }

          final saleToInsert = Sale(
            branchId: branchId,
            billNumber: effectiveBillNumber,
            total: rawSale.total,
            discount: rawSale.discount,
            tax: rawSale.tax,
            serviceCharge: rawSale.serviceCharge,
            taxableAmount: rawSale.taxableAmount,
            taxExemptAmount: rawSale.taxExemptAmount,
            taxZeroRatedAmount: rawSale.taxZeroRatedAmount,
            isVatEnabled: rawSale.isVatEnabled,
            vatRate: rawSale.vatRate,
            pricingType: rawSale.pricingType,
            invoiceType: rawSale.invoiceType,
            customerTin: rawSale.customerTin,
            customerVatNumber: rawSale.customerVatNumber,
            itemsCount: itemEntries.length,
            paymentMethod: rawSale.paymentMethod,
            customerId: resolvedCustomerId,
            customerName: rawSale.customerName,
            customerPhone: rawSale.customerPhone,
            notes: rawSale.notes,
            cashierName: rawSale.cashierName ?? 'CSV Import',
            employeeId: rawSale.employeeId,
            createdAt: rawSale.createdAt,
            synced: false,
            deleted: false,
          );

          final saleId = await _insertWithId(txn, 'sales', saleToInsert.toMap());
          await _addToSyncQueue('sales', saleId, 'INSERT', executor: txn);

          if (updateCustomerDebt &&
              saleToInsert.paymentMethod == 'credit' &&
              resolvedCustomerId != null) {
            await txn.rawUpdate('''
              UPDATE customers
              SET total_debt = total_debt + ?, updated_at = ?, synced = 0
              WHERE id = ?
            ''', [saleToInsert.total, nowIso, resolvedCustomerId]);
            await _addToSyncQueue('customers', resolvedCustomerId, 'UPDATE',
                executor: txn);
          }

          Future<void> ensurePlaceholderProduct() async {
            await txn.execute('''
              INSERT OR IGNORE INTO products
              (id, branch_id, name, price, created_at, updated_at, deleted, synced)
              VALUES
              (999999999, 1, 'System Service Placeholder', 0, ?, ?, 1, 1)
            ''', [nowIso, nowIso]);
          }

          int billItemCount = 0;
          for (final itemEntry in itemEntries) {
            final SaleItem rawItem = itemEntry['item'] as SaleItem;
            final String? barcode =
                (itemEntry['barcode'] as String?)?.trim();

            Map<String, Object?>? matchedProd;

            // 1. Direct productId match if supplied
            if (rawItem.productId > 0 && rawItem.productId != 999999999) {
              final rows = await txn.query(
                'products',
                columns: [
                  'id',
                  'name',
                  'cost_price',
                  'track_batches',
                  'stock',
                  'type'
                ],
                where: 'id = ? AND deleted = 0',
                whereArgs: [rawItem.productId],
                limit: 1,
              );
              if (rows.isNotEmpty) matchedProd = rows.first;
            }

            // 2. Barcode lookup
            if (matchedProd == null && barcode != null && barcode.isNotEmpty) {
              final rows = await txn.query(
                'products',
                columns: [
                  'id',
                  'name',
                  'cost_price',
                  'track_batches',
                  'stock',
                  'type'
                ],
                where: 'branch_id = ? AND deleted = 0 AND barcode = ?',
                whereArgs: [branchId, barcode],
                limit: 1,
              );
              if (rows.isNotEmpty) matchedProd = rows.first;
            }

            // 3. Exact case-insensitive name lookup
            if (matchedProd == null && rawItem.productName.trim().isNotEmpty) {
              final nameTrim = rawItem.productName.trim();
              final rows = await txn.query(
                'products',
                columns: [
                  'id',
                  'name',
                  'cost_price',
                  'track_batches',
                  'stock',
                  'type'
                ],
                where:
                    'branch_id = ? AND deleted = 0 AND (LOWER(TRIM(name)) = LOWER(?) OR LOWER(TRIM(COALESCE(name_sinhala, \'\'))) = LOWER(?))',
                whereArgs: [branchId, nameTrim, nameTrim],
                limit: 1,
              );
              if (rows.isNotEmpty) matchedProd = rows.first;
            }

            final int resolvedProductId;
            if (matchedProd == null) {
              await ensurePlaceholderProduct();
              resolvedProductId = 999999999;
              unmatchedProducts++;
            } else {
              resolvedProductId = matchedProd['id'] as int;
            }

            final double productCost =
                (matchedProd?['cost_price'] as num?)?.toDouble() ?? 0.0;
            final double effectiveCost =
                rawItem.costPrice > 0 ? rawItem.costPrice : productCost;

            if (deductStock &&
                matchedProd != null &&
                resolvedProductId != 999999999 &&
                ((matchedProd['type'] as String?) ?? 'product') == 'product') {
              final bool trackBatches =
                  (matchedProd['track_batches'] as int?) == 1;
              final double qtyToDeduct = rawItem.quantity;

              if (qtyToDeduct > 0) {
                if (trackBatches) {
                  final batches = await txn.query(
                    'product_batches',
                    where: 'product_id = ? AND deleted = 0 AND stock > 0',
                    whereArgs: [resolvedProductId],
                    orderBy: 'expiry_date ASC, created_at ASC',
                  );
                  double remaining = qtyToDeduct;
                  for (final batch in batches) {
                    if (remaining <= 0.0001) break;
                    final double bStock =
                        (batch['stock'] as num?)?.toDouble() ?? 0.0;
                    final int bId = batch['id'] as int;
                    final double take =
                        remaining > bStock ? bStock : remaining;

                    final int updated = await txn.rawUpdate('''
                      UPDATE product_batches
                      SET stock = stock - ?, updated_at = ?, synced = 0
                      WHERE id = ? AND deleted = 0 AND stock >= ?
                    ''', [take, nowIso, bId, take - 0.0001]);
                    if (updated == 0) {
                      throw Exception(
                          'Insufficient batch stock for "${rawItem.productName}"');
                    }
                    await _addToSyncQueue('product_batches', bId, 'UPDATE',
                        executor: txn);

                    final bHistId =
                        await _insertWithId(txn, 'batch_stock_history', {
                      'branch_id': branchId,
                      'batch_id': bId,
                      'product_id': resolvedProductId,
                      'quantity_change': -take,
                      'type': 'sale',
                      'reference_id': saleId,
                      'created_at': nowIso,
                    });
                    await _addToSyncQueue(
                        'batch_stock_history', bHistId, 'INSERT',
                        executor: txn);
                    remaining -= take;
                  }
                  if (remaining > 0.0001) {
                    throw Exception(
                        'Insufficient batch stock for "${rawItem.productName}"');
                  }
                  await txn.rawUpdate('''
                    UPDATE products
                    SET stock = COALESCE((
                      SELECT SUM(stock) FROM product_batches WHERE product_id = ? AND deleted = 0
                    ), 0.0),
                    updated_at = ?,
                    synced = 0
                    WHERE id = ?
                  ''', [resolvedProductId, nowIso, resolvedProductId]);
                } else {
                  final int updated = await txn.rawUpdate('''
                    UPDATE products
                    SET stock = stock - ?, updated_at = ?, synced = 0
                    WHERE id = ? AND stock >= ?
                  ''', [
                    qtyToDeduct,
                    nowIso,
                    resolvedProductId,
                    qtyToDeduct - 0.0001
                  ]);
                  if (updated == 0) {
                    throw Exception(
                        'Insufficient stock for "${rawItem.productName}". Enable historical mode to import without deducting current stock.');
                  }
                }
                await _addToSyncQueue('products', resolvedProductId, 'UPDATE',
                    executor: txn);

                final histId = await _insertWithId(txn, 'stock_history', {
                  'branch_id': branchId,
                  'product_id': resolvedProductId,
                  'quantity_change': -qtyToDeduct,
                  'type': 'sale',
                  'reference_id': saleId,
                  'notes': 'CSV Sales Import ($effectiveBillNumber)',
                  'created_at': nowIso,
                });
                await _addToSyncQueue('stock_history', histId, 'INSERT',
                    executor: txn);
              }
            }

            final saleItem = SaleItem(
              saleId: saleId,
              productId: resolvedProductId,
              itemType: matchedProd?['type'] as String? ?? rawItem.itemType,
              productName: rawItem.productName,
              quantity: rawItem.quantity,
              unitPrice: rawItem.unitPrice,
              total: rawItem.total,
              costPrice: effectiveCost,
              discount: rawItem.discount,
              soldUnit: rawItem.soldUnit,
              soldQuantity: rawItem.soldQuantity ?? rawItem.quantity,
              sellingMode: rawItem.sellingMode,
              packSize: rawItem.packSize,
              taxStatus: rawItem.taxStatus,
              taxRate: rawItem.taxRate,
              taxAmount: rawItem.taxAmount,
              taxableAmount: rawItem.taxableAmount,
            );
            await _insertWithId(txn, 'sale_items', saleItem.toMap());
            billItemCount++;
          }

          importedBills++;
          importedItems += billItemCount;
        });
      } catch (e) {
        failedBills++;
        errors.add('Bill ${rawSale.billNumber}: $e');
      }
    }

    return {
      'importedBills': importedBills,
      'importedItems': importedItems,
      'skippedBills': skippedBills,
      'unmatchedProducts': unmatchedProducts,
      'failedBills': failedBills,
      'errors': errors,
    };
  }

  // ==================== DAY-BY-DAY DEEP ANALYTICS ====================

  Future<Map<String, dynamic>> _getDayFinancialSnapshot(
    dynamic db,
    DateTime start,
    DateTime end,
    int branchId, {
    bool includeCollections = false,
  }) async {
    final startIso = start.toIso8601String();
    final endIso = end.toIso8601String();

    final salesRes = await db.rawQuery('''
      SELECT
        COALESCE(SUM(total), 0.0) as revenue,
        COALESCE(SUM(discount), 0.0) as discounts,
        COUNT(*) as bill_count,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method,'cash')) = 'cash' THEN total ELSE 0 END), 0.0) as cash,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method,'cash')) = 'card' THEN total ELSE 0 END), 0.0) as card,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method,'cash')) = 'credit' THEN total ELSE 0 END), 0.0) as credit,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method,'cash')) NOT IN ('cash','card','credit') THEN total ELSE 0 END), 0.0) as other
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at BETWEEN ? AND ?
    ''', [branchId, branchId, startIso, endIso]);

    final row = salesRes.first;
    final double revenue = (row['revenue'] as num?)?.toDouble() ?? 0.0;
    final double discounts = (row['discounts'] as num?)?.toDouble() ?? 0.0;
    final int billCount = (row['bill_count'] as num?)?.toInt() ?? 0;
    final double cash = (row['cash'] as num?)?.toDouble() ?? 0.0;
    final double card = (row['card'] as num?)?.toDouble() ?? 0.0;
    final double credit = (row['credit'] as num?)?.toDouble() ?? 0.0;
    final double other = (row['other'] as num?)?.toDouble() ?? 0.0;

    final cogsRes = await db.rawQuery('''
      SELECT COALESCE(SUM(si.cost_price * si.quantity), 0.0) as cogs
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
    ''', [branchId, branchId, startIso, endIso]);
    final double cogs = (cogsRes.first['cogs'] as num?)?.toDouble() ?? 0.0;

    final expRes = await db.rawQuery('''
      SELECT COALESCE(SUM(amount), 0.0) as expenses
      FROM expenses
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND date BETWEEN ? AND ?
    ''', [branchId, branchId, startIso, endIso]);
    final double expenses =
        (expRes.first['expenses'] as num?)?.toDouble() ?? 0.0;

    final refRes = await db.rawQuery('''
      SELECT COALESCE(SUM(refund_amount), 0.0) as refunds
      FROM sales_returns
      WHERE (branch_id = ? OR ? = 0) AND return_date BETWEEN ? AND ?
    ''', [branchId, branchId, startIso, endIso]);
    final double refunds =
        (refRes.first['refunds'] as num?)?.toDouble() ?? 0.0;

    double collections = 0.0;
    if (includeCollections) {
      final colRes = await db.rawQuery('''
        SELECT COALESCE(SUM(cp.amount), 0.0) as collected
        FROM customer_payments cp
        JOIN customers c ON cp.customer_id = c.id
        WHERE c.deleted = 0 AND cp.amount > 0 AND (c.branch_id = ? OR ? = 0) AND cp.payment_date BETWEEN ? AND ?
      ''', [branchId, branchId, startIso, endIso]);
      collections = (colRes.first['collected'] as num?)?.toDouble() ?? 0.0;
    }

    final double grossProfit = revenue - cogs;
    final double netProfit = grossProfit - expenses - refunds;
    final double expectedDrawerCash = cash + collections - expenses - refunds;

    return {
      'revenue': revenue,
      'discounts': discounts,
      'bill_count': billCount,
      'avg_bill': billCount > 0 ? revenue / billCount : 0.0,
      'cogs': cogs,
      'gross_profit': grossProfit,
      'expenses': expenses,
      'refunds': refunds,
      'net_profit': netProfit,
      'margin_pct': revenue > 0 ? (grossProfit / revenue) * 100.0 : 0.0,
      'cash': cash,
      'card': card,
      'credit': credit,
      'other': other,
      'collections': collections,
      'expected_drawer_cash': expectedDrawerCash,
    };
  }

  /// Comprehensive single-day analytics with fair same-time & full-day comparisons
  /// against Yesterday and Same-Weekday-Last-Week, plus Top Items, Movers, and Discount Alerts.
  Future<Map<String, dynamic>> getDailyDeepDive(
      DateTime date, int branchId) async {
    final db = await database;
    final now = DateTime.now();
    final dayStart = DateTime(date.year, date.month, date.day);
    final dayEnd = DateTime(date.year, date.month, date.day, 23, 59, 59, 999);
    final isToday = date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;

    final yestStart = dayStart.subtract(const Duration(days: 1));
    final yestEnd = isToday
        ? DateTime(yestStart.year, yestStart.month, yestStart.day, now.hour,
            now.minute, now.second, now.millisecond)
        : DateTime(
            yestStart.year, yestStart.month, yestStart.day, 23, 59, 59, 999);
    final yestFullEnd = DateTime(
        yestStart.year, yestStart.month, yestStart.day, 23, 59, 59, 999);

    final lastWeekStart = dayStart.subtract(const Duration(days: 7));
    final lastWeekEnd = isToday
        ? DateTime(lastWeekStart.year, lastWeekStart.month, lastWeekStart.day,
            now.hour, now.minute, now.second, now.millisecond)
        : DateTime(lastWeekStart.year, lastWeekStart.month, lastWeekStart.day,
            23, 59, 59, 999);

    final selectedSnap = await _getDayFinancialSnapshot(
        db, dayStart, dayEnd, branchId,
        includeCollections: true);
    final yesterdayCompareSnap =
        await _getDayFinancialSnapshot(db, yestStart, yestEnd, branchId);
    final lastWeekCompareSnap =
        await _getDayFinancialSnapshot(db, lastWeekStart, lastWeekEnd, branchId);

    // Fetch hourly slots for both Yesterday and Selected Day in 1 contiguous query
    final hourlyRows = await db.rawQuery('''
      SELECT created_at, total
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at BETWEEN ? AND ?
    ''', [branchId, branchId, yestStart.toIso8601String(), dayEnd.toIso8601String()]);

    final selectedHourly = List<double>.filled(7, 0.0);
    final yesterdayHourly = List<double>.filled(7, 0.0);
    for (final r in hourlyRows) {
      final dt = DateTime.tryParse((r['created_at'] ?? '').toString());
      final total = (r['total'] as num?)?.toDouble() ?? 0.0;
      if (dt == null) continue;
      final h = dt.hour;
      final slot = h < 10
          ? 0
          : (h < 12 ? 1 : (h < 14 ? 2 : (h < 16 ? 3 : (h < 18 ? 4 : (h < 20 ? 5 : 6)))));
      if (!dt.isBefore(dayStart) && !dt.isAfter(dayEnd)) {
        selectedHourly[slot] += total;
      } else if (!dt.isBefore(yestStart) && !dt.isAfter(yestFullEnd)) {
        yesterdayHourly[slot] += total;
      }
    }

    // Single combined query for Selected Day & Yesterday items
    final dayStartIso = dayStart.toIso8601String();
    final combinedItemsRows = await db.rawQuery('''
      SELECT
        si.product_name as name,
        CASE WHEN s.created_at >= ? THEN 1 ELSE 0 END as is_sel,
        SUM(si.quantity) as qty,
        SUM(si.total) as revenue,
        SUM(si.total - (si.cost_price * si.quantity)) as profit
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0
        AND s.created_at BETWEEN ? AND ?
      GROUP BY si.product_name, is_sel
    ''', [dayStartIso, branchId, branchId, yestStart.toIso8601String(), dayEnd.toIso8601String()]);

    final topItems = <Map<String, dynamic>>[];
    final selMap = <String, Map<String, double>>{};
    final yestMap = <String, Map<String, double>>{};
    for (final r in combinedItemsRows) {
      final name = (r['name'] ?? '').toString();
      if (name.isEmpty) continue;
      final qty = (r['qty'] as num?)?.toDouble() ?? 0.0;
      final rev = (r['revenue'] as num?)?.toDouble() ?? 0.0;
      final profit = (r['profit'] as num?)?.toDouble() ?? 0.0;
      if ((r['is_sel'] as num?)?.toInt() == 1) {
        selMap[name] = {'qty': qty, 'rev': rev};
        topItems.add({
          'name': name,
          'qty': qty,
          'revenue': rev,
          'profit': profit,
        });
      } else {
        yestMap[name] = {'qty': qty, 'rev': rev};
      }
    }
    topItems.sort(
        (a, b) => (b['revenue'] as double).compareTo(a['revenue'] as double));

    final allProductNames = <String>{...selMap.keys, ...yestMap.keys};
    final movers = <Map<String, dynamic>>[];
    for (final name in allProductNames) {
      final curRev = selMap[name]?['rev'] ?? 0.0;
      final prevRev = yestMap[name]?['rev'] ?? 0.0;
      final diff = curRev - prevRev;
      if (diff.abs() < 1) continue;
      movers.add({
        'name': name,
        'today_rev': curRev,
        'yesterday_rev': prevRev,
        'diff': diff,
        'today_qty': selMap[name]?['qty'] ?? 0.0,
        'yesterday_qty': yestMap[name]?['qty'] ?? 0.0,
      });
    }
    final risers = movers.where((m) => (m['diff'] as double) > 0).toList()
      ..sort((a, b) => (b['diff'] as double).compareTo(a['diff'] as double));
    final droppers = movers.where((m) => (m['diff'] as double) < 0).toList()
      ..sort((a, b) => (a['diff'] as double).compareTo(b['diff'] as double));

    // High-discount bills on selected date
    final highDiscountBills = await db.rawQuery('''
      SELECT bill_number, total, discount, payment_method, cashier_name, created_at
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0
        AND discount > 0 AND created_at BETWEEN ? AND ?
      ORDER BY discount DESC
      LIMIT 5
    ''', [branchId, branchId, dayStartIso, dayEnd.toIso8601String()]);

    return {
      'date': dayStartIso,
      'is_today': isToday,
      'selected': selectedSnap,
      'yesterday_compare': yesterdayCompareSnap,
      'last_week_compare': lastWeekCompareSnap,
      'hourly_selected': selectedHourly,
      'hourly_yesterday': yesterdayHourly,
      'top_items': topItems.take(8).toList(),
      'risers': risers.take(4).toList(),
      'droppers': droppers.take(4).toList(),
      'high_discount_bills': highDiscountBills
          .map((r) => Map<String, dynamic>.from(r))
          .toList(),
    };
  }

  /// Day-by-day breakdown table (last [days] days ending on [endDate]) including
  /// bills, revenue, gross profit, expenses, refunds, net profit, and payment mix.
  Future<List<Map<String, dynamic>>> getDayByDayBreakdown(
      DateTime endDate, int days, int branchId) async {
    final db = await database;
    final endDay = DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59, 999);
    final startDay = DateTime(endDate.year, endDate.month, endDate.day)
        .subtract(Duration(days: days - 1));
    final startIso = startDay.toIso8601String();
    final endIso = endDay.toIso8601String();

    final salesRows = await db.rawQuery('''
      SELECT
        DATE(created_at) as d,
        COUNT(*) as bill_count,
        COALESCE(SUM(total), 0.0) as revenue,
        COALESCE(SUM(discount), 0.0) as discounts,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method,'cash')) = 'cash' THEN total ELSE 0 END), 0.0) as cash_sales,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method,'cash')) = 'card' THEN total ELSE 0 END), 0.0) as card_sales,
        COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method,'cash')) = 'credit' THEN total ELSE 0 END), 0.0) as credit_sales
      FROM sales
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND created_at BETWEEN ? AND ?
      GROUP BY DATE(created_at)
    ''', [branchId, branchId, startIso, endIso]);

    final cogsRows = await db.rawQuery('''
      SELECT
        DATE(s.created_at) as d,
        COALESCE(SUM(si.cost_price * si.quantity), 0.0) as cogs
      FROM sale_items si
      JOIN sales s ON si.sale_id = s.id
      WHERE (s.branch_id = ? OR ? = 0) AND s.deleted = 0 AND s.created_at BETWEEN ? AND ?
      GROUP BY DATE(s.created_at)
    ''', [branchId, branchId, startIso, endIso]);

    final expRows = await db.rawQuery('''
      SELECT DATE(date) as d, COALESCE(SUM(amount), 0.0) as expenses
      FROM expenses
      WHERE (branch_id = ? OR ? = 0) AND deleted = 0 AND date BETWEEN ? AND ?
      GROUP BY DATE(date)
    ''', [branchId, branchId, startIso, endIso]);

    final refRows = await db.rawQuery('''
      SELECT DATE(return_date) as d, COALESCE(SUM(refund_amount), 0.0) as refunds
      FROM sales_returns
      WHERE (branch_id = ? OR ? = 0) AND return_date BETWEEN ? AND ?
      GROUP BY DATE(return_date)
    ''', [branchId, branchId, startIso, endIso]);

    final colRows = await db.rawQuery('''
      SELECT DATE(cp.payment_date) as d, COALESCE(SUM(cp.amount), 0.0) as collections
      FROM customer_payments cp
      JOIN customers c ON cp.customer_id = c.id
      WHERE c.deleted = 0 AND cp.amount > 0 AND (c.branch_id = ? OR ? = 0) AND cp.payment_date BETWEEN ? AND ?
      GROUP BY DATE(cp.payment_date)
    ''', [branchId, branchId, startIso, endIso]);

    final salesMap = {for (final r in salesRows) (r['d'] ?? '').toString(): r};
    final cogsMap = {
      for (final r in cogsRows)
        (r['d'] ?? '').toString(): (r['cogs'] as num?)?.toDouble() ?? 0.0
    };
    final expMap = {
      for (final r in expRows)
        (r['d'] ?? '').toString(): (r['expenses'] as num?)?.toDouble() ?? 0.0
    };
    final refMap = {
      for (final r in refRows)
        (r['d'] ?? '').toString(): (r['refunds'] as num?)?.toDouble() ?? 0.0
    };
    final colMap = {
      for (final r in colRows)
        (r['d'] ?? '').toString(): (r['collections'] as num?)?.toDouble() ?? 0.0
    };

    final result = <Map<String, dynamic>>[];
    for (int i = days - 1; i >= 0; i--) {
      final d = DateTime(endDay.year, endDay.month, endDay.day)
          .subtract(Duration(days: i));
      final key =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final sr = salesMap[key];
      final revenue = (sr?['revenue'] as num?)?.toDouble() ?? 0.0;
      final billCount = (sr?['bill_count'] as num?)?.toInt() ?? 0;
      final discounts = (sr?['discounts'] as num?)?.toDouble() ?? 0.0;
      final cashSales = (sr?['cash_sales'] as num?)?.toDouble() ?? 0.0;
      final cardSales = (sr?['card_sales'] as num?)?.toDouble() ?? 0.0;
      final creditSales = (sr?['credit_sales'] as num?)?.toDouble() ?? 0.0;
      final cogs = cogsMap[key] ?? 0.0;
      final expenses = expMap[key] ?? 0.0;
      final refunds = refMap[key] ?? 0.0;
      final collections = colMap[key] ?? 0.0;
      final grossProfit = revenue - cogs;
      final netProfit = grossProfit - expenses - refunds;
      final marginPct = revenue > 0 ? (grossProfit / revenue) * 100.0 : 0.0;

      result.add({
        'date': key,
        'bill_count': billCount,
        'revenue': revenue,
        'discounts': discounts,
        'cogs': cogs,
        'gross_profit': grossProfit,
        'margin_pct': marginPct,
        'expenses': expenses,
        'refunds': refunds,
        'net_profit': netProfit,
        'cash_sales': cashSales,
        'card_sales': cardSales,
        'credit_sales': creditSales,
        'collections': collections,
      });
    }
    return result;
  }
}
