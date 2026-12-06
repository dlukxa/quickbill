import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/sync_gateway.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String _projectId = 'demo-quickbill-test';
const String _functionsUrl = 'http://127.0.0.1:5001/$_projectId/us-central1';
const String _authUrl = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1';

class _TestAuthAdapter implements SyncAuthAdapter {
  final String idToken;
  final String deviceId;
  final int branchId;

  _TestAuthAdapter({
    required this.idToken,
    required this.deviceId,
    required this.branchId,
  });

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async => idToken;
  @override
  Future<String?> getDeviceId() async => deviceId;
  @override
  Future<int?> getBranchId() async => branchId;
}

Future<Database> _openDeviceDb() async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(singleInstance: false),
  );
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
  await db.execute('''
    CREATE TABLE products (
      id INTEGER PRIMARY KEY,
      name TEXT NOT NULL,
      branch_id INTEGER DEFAULT 1,
      deleted INTEGER DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE product_batches (
      id INTEGER PRIMARY KEY,
      product_id INTEGER NOT NULL,
      selling_price REAL DEFAULT 0,
      manufacture_date TEXT,
      expiry_date TEXT,
      stock REAL NOT NULL DEFAULT 0,
      needs_reconciliation INTEGER NOT NULL DEFAULT 0,
      branch_id INTEGER DEFAULT 1
    )
  ''');
  await db.execute('''
    CREATE TABLE sales (
      id INTEGER PRIMARY KEY,
      total REAL NOT NULL,
      branch_id INTEGER DEFAULT 1
    )
  ''');
  await db.execute('''
    CREATE TABLE purchases (
      id INTEGER PRIMARY KEY,
      total REAL NOT NULL,
      branch_id INTEGER DEFAULT 1
    )
  ''');
  await SyncEngine.ensureSyncMetadataTables(db);
  return db;
}

Future<void> _applyDoc(Transaction txn, String table, Map<String, dynamic> doc) async {
  final id = int.parse(doc['id'].toString());
  if (table == 'products') {
    await txn.insert(
      'products',
      {
        'id': id,
        'name': doc['name'] ?? '',
        'branch_id': (doc['branch_id'] as num?)?.toInt() ?? 1,
        'deleted': (doc['deleted'] as num?)?.toInt() ?? 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  } else if (table == 'product_batches') {
    await txn.insert(
      'product_batches',
      {
        'id': id,
        'product_id': (doc['product_id'] as num?)?.toInt() ?? 0,
        'selling_price': (doc['selling_price'] as num?)?.toDouble() ?? 0,
        'manufacture_date': doc['manufacture_date'],
        'expiry_date': doc['expiry_date'],
        'stock': (doc['stock'] as num?)?.toDouble() ?? 0,
        'needs_reconciliation': doc['needs_reconciliation'] == true ? 1 : 0,
        'branch_id': (doc['branch_id'] as num?)?.toInt() ?? 1,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  } else if (table == 'sales') {
    await txn.insert(
      'sales',
      {
        'id': id,
        'total': (doc['total'] as num?)?.toDouble() ?? 0,
        'branch_id': (doc['branch_id'] as num?)?.toInt() ?? 1,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  } else if (table == 'purchases') {
    await txn.insert(
      'purchases',
      {
        'id': id,
        'total': (doc['total'] as num?)?.toDouble() ?? 0,
        'branch_id': (doc['branch_id'] as num?)?.toInt() ?? 1,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}

Future<String> _pairTerminal(Dio dio, String ownerToken, String deviceId, int branchId) async {
  final chRes = await dio.post(
    '$_functionsUrl/createPairingChallenge',
    data: {'deviceId': deviceId, 'deviceName': deviceId, 'platform': 'macos'},
  );
  final challengeId = chRes.data['challengeId'] as String;
  final nonce = chRes.data['nonce'] as String;

  await dio.post(
    '$_functionsUrl/authorizePairing',
    data: {
      'data': {'challengeId': challengeId, 'nonce': nonce, 'branchId': branchId}
    },
    options: Options(headers: {'Authorization': 'Bearer $ownerToken'}),
  );

  final claimRes = await dio.post(
    '$_functionsUrl/claimPairingToken',
    data: {'challengeId': challengeId, 'nonce': nonce, 'deviceId': deviceId},
  );
  final exchangeRes = await dio.post(
    '$_authUrl/accounts:signInWithCustomToken?key=fake-api-key',
    data: {'token': claimRes.data['customToken'], 'returnSecureToken': true},
  );
  return exchangeRes.data['idToken'] as String;
}

void main() {
  test('Cross-Device: Mobile & Desktop bidirectional sync, offline conflict, and branch isolation', () async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
    ));

    final ownerEmail = 'cross_${DateTime.now().millisecondsSinceEpoch}@test.com';
    final signUpRes = await dio.post(
      '$_authUrl/accounts:signUp?key=fake-api-key',
      data: {'email': ownerEmail, 'password': 'Password123!', 'returnSecureToken': true},
    );
    final ownerToken = signUpRes.data['idToken'] as String;

    // Pair Mobile (branch 1), Desktop (branch 1), and Branch-2 terminal
    final mobileToken = await _pairTerminal(dio, ownerToken, 'mobile_b1', 1);
    final desktopToken = await _pairTerminal(dio, ownerToken, 'desktop_b1', 1);
    final branch2Token = await _pairTerminal(dio, ownerToken, 'desktop_b2', 2);

    final mobileEngine = SyncEngine(
      gateway: SyncGatewayClient(
        authAdapter: _TestAuthAdapter(idToken: mobileToken, deviceId: 'mobile_b1', branchId: 1),
        baseUrl: _functionsUrl,
        allowInsecureLocalhost: true,
      ),
      authAdapter: _TestAuthAdapter(idToken: mobileToken, deviceId: 'mobile_b1', branchId: 1),
    );
    final desktopEngine = SyncEngine(
      gateway: SyncGatewayClient(
        authAdapter: _TestAuthAdapter(idToken: desktopToken, deviceId: 'desktop_b1', branchId: 1),
        baseUrl: _functionsUrl,
        allowInsecureLocalhost: true,
      ),
      authAdapter: _TestAuthAdapter(idToken: desktopToken, deviceId: 'desktop_b1', branchId: 1),
    );
    final branch2Engine = SyncEngine(
      gateway: SyncGatewayClient(
        authAdapter: _TestAuthAdapter(idToken: branch2Token, deviceId: 'desktop_b2', branchId: 2),
        baseUrl: _functionsUrl,
        allowInsecureLocalhost: true,
      ),
      authAdapter: _TestAuthAdapter(idToken: branch2Token, deviceId: 'desktop_b2', branchId: 2),
    );

    final mobileDb = await _openDeviceDb();
    final desktopDb = await _openDeviceDb();
    final branch2Db = await _openDeviceDb();

    // 1. Mobile creates product + batch (stock +6, price 150, mfg/exp) + offline sale (-5)
    await mobileDb.insert('sync_queue', {
      'table_name': 'products',
      'record_id': 1,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 1, 'name': 'Mobile Coffee', 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
    });
    await mobileDb.insert('sync_queue', {
      'table_name': 'product_batches',
      'record_id': 10,
      'operation': 'INSERT',
      'data': jsonEncode({
        'id': 10,
        'product_id': 1,
        'selling_price': 150.0,
        'manufacture_date': '2026-01-01',
        'expiry_date': '2027-01-01',
        'branch_id': 1,
      }),
      'created_at': DateTime.now().toIso8601String(),
    });
    await mobileDb.insert('sync_queue', {
      'table_name': 'batch_stock_history',
      'record_id': 100,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 100, 'batch_id': 10, 'quantity_change': 6, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
    });
    await mobileDb.insert('sync_queue', {
      'table_name': 'sales',
      'record_id': 501,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 501, 'total': 750.0, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
    });
    await mobileDb.insert('sync_queue', {
      'table_name': 'batch_stock_history',
      'record_id': 101,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 101, 'batch_id': 10, 'quantity_change': -5, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
    });

    // 2. Desktop creates purchase + offline sale (-4)
    await desktopDb.insert('sync_queue', {
      'table_name': 'purchases',
      'record_id': 601,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 601, 'total': 500.0, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
    });
    await desktopDb.insert('sync_queue', {
      'table_name': 'sales',
      'record_id': 502,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 502, 'total': 600.0, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
    });
    await desktopDb.insert('sync_queue', {
      'table_name': 'batch_stock_history',
      'record_id': 102,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 102, 'batch_id': 10, 'quantity_change': -4, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
    });

    // Push both queues
    final mPush = await mobileEngine.pushPendingQueue(db: mobileDb, loadRecord: (_, __) async => null);
    expect(mPush.accepted, 5);
    final dPush = await desktopEngine.pushPendingQueue(db: desktopDb, loadRecord: (_, __) async => null);
    expect(dPush.accepted, 3);

    // Pull on both
    for (final tbl in ['products', 'product_batches', 'sales', 'purchases']) {
      await desktopEngine.pullTable(db: desktopDb, table: tbl, applyDoc: _applyDoc);
      await mobileEngine.pullTable(db: mobileDb, table: tbl, applyDoc: _applyDoc);
      await branch2Engine.pullTable(db: branch2Db, table: tbl, applyDoc: _applyDoc);
    }

    // Verify Desktop received Mobile product, batch (price/dates/reconciliation), and both sales
    final dProducts = await desktopDb.query('products');
    expect(dProducts.length, 1);
    expect(dProducts.first['name'], 'Mobile Coffee');

    final dBatches = await desktopDb.query('product_batches');
    expect(dBatches.length, 1);
    expect(dBatches.first['selling_price'], 150.0);
    expect(dBatches.first['manufacture_date'], '2026-01-01');
    expect(dBatches.first['expiry_date'], '2027-01-01');
    expect(dBatches.first['stock'], -3.0);
    expect(dBatches.first['needs_reconciliation'], 1);

    final dSales = await desktopDb.query('sales');
    expect(dSales.length, 2);

    // Verify Mobile received Desktop purchase and both sales
    final mPurchases = await mobileDb.query('purchases');
    expect(mPurchases.length, 1);
    final mSales = await mobileDb.query('sales');
    expect(mSales.length, 2);

    // Verify Branch 2 isolation: Branch 2 sees 0 records from Branch 1
    expect(await branch2Db.query('products'), isEmpty);
    expect(await branch2Db.query('sales'), isEmpty);

    await mobileDb.close();
    await desktopDb.close();
    await branch2Db.close();
  });
}
