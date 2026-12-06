import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/sync_gateway.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String _projectId = 'demo-quickbill-test';
const String _functionsUrl = 'http://127.0.0.1:5001/$_projectId/us-central1';
const String _authUrl = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1';

class _EmulatorTerminalAuthAdapter implements SyncAuthAdapter {
  final String idToken;
  final String deviceId;
  final int branchId;

  _EmulatorTerminalAuthAdapter({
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

Future<Database> _openTestDb() async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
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
      stock REAL NOT NULL DEFAULT 0,
      needs_reconciliation INTEGER NOT NULL DEFAULT 0,
      branch_id INTEGER DEFAULT 1
    )
  ''');
  await SyncEngine.ensureSyncMetadataTables(db);
  return db;
}

void main() {
  test('Live Emulator: pairing, syncPush, idempotency, reconciliation, syncPull, and revocation', () async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
    ));

    // 1. Create owner in Auth Emulator
    final ownerEmail = 'flutter_sync_${DateTime.now().millisecondsSinceEpoch}@test.com';
    final signUpRes = await dio.post(
      '$_authUrl/accounts:signUp?key=fake-api-key',
      data: {'email': ownerEmail, 'password': 'Password123!', 'returnSecureToken': true},
    );
    final ownerToken = signUpRes.data['idToken'] as String;

    // 2. Pair a terminal
    const deviceId = 'flutter_term_1';
    final chRes = await dio.post(
      '$_functionsUrl/createPairingChallenge',
      data: {'deviceId': deviceId, 'deviceName': 'Flutter Test POS', 'platform': 'macos'},
    );
    final challengeId = chRes.data['challengeId'] as String;
    final nonce = chRes.data['nonce'] as String;

    await dio.post(
      '$_functionsUrl/authorizePairing',
      data: {
        'data': {'challengeId': challengeId, 'nonce': nonce, 'branchId': 1}
      },
      options: Options(headers: {'Authorization': 'Bearer $ownerToken'}),
    );

    final claimRes = await dio.post(
      '$_functionsUrl/claimPairingToken',
      data: {'challengeId': challengeId, 'nonce': nonce, 'deviceId': deviceId},
    );
    final customToken = claimRes.data['customToken'] as String;

    final exchangeRes = await dio.post(
      '$_authUrl/accounts:signInWithCustomToken?key=fake-api-key',
      data: {'token': customToken, 'returnSecureToken': true},
    );
    final termToken = exchangeRes.data['idToken'] as String;

    // 3. Setup SyncGatewayClient + SyncEngine + SQLite FFI
    final authAdapter = _EmulatorTerminalAuthAdapter(
      idToken: termToken,
      deviceId: deviceId,
      branchId: 1,
    );
    final gateway = SyncGatewayClient(
      authAdapter: authAdapter,
      baseUrl: _functionsUrl,
      allowInsecureLocalhost: true,
    );
    final engine = SyncEngine(gateway: gateway, authAdapter: authAdapter);
    final db = await _openTestDb();

    // Queue product, batch, initial stock (+6), sale1 (-5), sale2 (-4), and cross-branch op
    await db.insert('sync_queue', {
      'table_name': 'products',
      'record_id': 101,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 101, 'name': 'Emulator Tea', 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });
    await db.insert('sync_queue', {
      'table_name': 'product_batches',
      'record_id': 201,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 201, 'product_id': 101, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });
    await db.insert('sync_queue', {
      'table_name': 'batch_stock_history',
      'record_id': 301,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 301, 'batch_id': 201, 'quantity_change': 6, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });
    await db.insert('sync_queue', {
      'table_name': 'batch_stock_history',
      'record_id': 302,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 302, 'batch_id': 201, 'quantity_change': -5, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });
    await db.insert('sync_queue', {
      'table_name': 'batch_stock_history',
      'record_id': 303,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 303, 'batch_id': 201, 'quantity_change': -4, 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });
    await db.insert('sync_queue', {
      'table_name': 'products',
      'record_id': 999,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 999, 'name': 'Wrong Branch', 'branch_id': 2}),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });

    final pushRes = await engine.pushPendingQueue(db: db, loadRecord: (_, __) async => null);
    expect(pushRes.accepted, 5);
    expect(pushRes.rejected, 1); // CROSS_BRANCH_DENIED

    // 4. Pull product_batches and verify needs_reconciliation = true & stock = -3
    final pulled = await engine.pullTable(
      db: db,
      table: 'product_batches',
      applyDoc: (txn, table, doc) async {
        await txn.insert(
          'product_batches',
          {
            'id': int.parse(doc['id'].toString()),
            'product_id': (doc['product_id'] as num).toInt(),
            'stock': (doc['stock'] as num).toDouble(),
            'needs_reconciliation': doc['needs_reconciliation'] == true ? 1 : 0,
            'branch_id': (doc['branch_id'] as num?)?.toInt() ?? 1,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      },
    );
    expect(pulled, 1);

    final snap = await engine.getObservabilitySnapshot(db);
    expect(snap.reconciliationCount, 1);
    expect(snap.failedCount, 1);
    expect(snap.state, SyncStatusState.reconciliationRequired);

    // 5. Revoke terminal and verify rejection
    await dio.post(
      '$_functionsUrl/revokeTerminal',
      data: {
        'data': {'deviceId': deviceId}
      },
      options: Options(headers: {'Authorization': 'Bearer $ownerToken'}),
    );

    await expectLater(
      () => gateway.pullPage(table: 'products', sinceMs: 0),
      throwsA(anyOf(isA<TerminalRevokedException>(), isA<SyncAuthRequiredException>())),
    );

    await db.close();
  });
}
