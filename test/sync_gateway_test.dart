import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickbill/services/sync_gateway.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeAuthAdapter implements SyncAuthAdapter {
  String? token = 'initial_token';
  int refreshCount = 0;
  bool revoked = false;

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    if (revoked) throw TerminalRevokedException();
    if (forceRefresh) {
      refreshCount++;
      token = 'refreshed_token_$refreshCount';
    }
    return token;
  }

  @override
  Future<String?> getDeviceId() async => 'term_test_1';

  @override
  Future<int?> getBranchId() async => 1;
}

Future<Database> _openInMemoryDb() async {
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
  test('SyncEngine: push, duplicate, partial failure, network error, and stable opId', () async {
    final db = await _openInMemoryDb();
    final auth = _FakeAuthAdapter();

    await db.insert('products', {'id': 10, 'name': 'Soap', 'branch_id': 1});
    final q1 = await db.insert('sync_queue', {
      'table_name': 'products',
      'record_id': 10,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 10, 'name': 'Soap', 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });
    final q2 = await db.insert('sync_queue', {
      'table_name': 'products',
      'record_id': 11,
      'operation': 'INSERT',
      'data': jsonEncode({'id': 11, 'name': 'Shampoo', 'branch_id': 1}),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });
    // Disallowed table
    await db.insert('sync_queue', {
      'table_name': 'evil_table',
      'record_id': 1,
      'operation': 'INSERT',
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });

    final seenOpIds = <String>[];
    bool failNextWithNetwork = true;

    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        if (failNextWithNetwork) {
          failNextWithNetwork = false;
          return handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            message: 'Offline',
          ));
        }
        final ops = (options.data['operations'] as List).cast<Map<String, dynamic>>();
        for (final op in ops) {
          seenOpIds.add(op['opId'] as String);
        }
        return handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: {
            'results': [
              {'opId': ops[0]['opId'], 'status': 'accepted'},
              {'opId': ops[1]['opId'], 'status': 'duplicate'},
            ],
          },
        ));
      },
    ));

    final gateway = SyncGatewayClient(
      authAdapter: auth,
      dio: dio,
      baseUrl: 'https://example.com',
    );
    final engine = SyncEngine(gateway: gateway, authAdapter: auth);

    // 1. Network failure must preserve sync_queue entries
    await expectLater(
      () => engine.pushPendingQueue(db: db, loadRecord: (_, __) async => null),
      throwsA(isA<SyncNetworkException>()),
    );
    final stillPending = await db.query('sync_queue', where: 'synced = 0');
    expect(stillPending.length, 2); // evil_table was marked -1, 2 valid remain 0

    // 2. Retry succeeds with same stable opIds
    final res = await engine.pushPendingQueue(db: db, loadRecord: (_, __) async => null);
    expect(res.accepted, 1);
    expect(res.duplicate, 1);
    expect(seenOpIds, [
      SyncEngine.buildStableOpId('term_test_1', q1),
      SyncEngine.buildStableOpId('term_test_1', q2),
    ]);

    final remaining = await db.query('sync_queue', where: 'synced = 0');
    expect(remaining, isEmpty);

    await db.close();
  });

  test('SyncEngine: pull pagination, atomic rollback, and cursor persistence', () async {
    final db = await _openInMemoryDb();
    final auth = _FakeAuthAdapter();

    int callCount = 0;
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        callCount++;
        if (callCount == 1) {
          return handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'table': 'products',
              'docs': [
                {'id': 1, 'name': 'A', 'branch_id': 1, 'server_updated_at': 1000},
              ],
              'nextCursorMs': 1000,
              'hasMore': true,
            },
          ));
        }
        return handler.resolve(Response(
          requestOptions: options,
          statusCode: 200,
          data: {
            'table': 'products',
            'docs': [
              {'id': 2, 'name': 'B', 'branch_id': 1, 'server_updated_at': 2000},
            ],
            'nextCursorMs': 2000,
            'hasMore': false,
          },
        ));
      },
    ));

    final gateway = SyncGatewayClient(authAdapter: auth, dio: dio, baseUrl: 'https://example.com');
    final engine = SyncEngine(gateway: gateway, authAdapter: auth);

    // Simulate failure on page 2 -> page 1 committed (cursor 1000), page 2 rolled back!
    await expectLater(
      () => engine.pullTable(
        db: db,
        table: 'products',
        applyDoc: (txn, table, doc) async {
          if (doc['id'] == 2) {
            throw StateError('Simulated mid-page crash');
          }
          await txn.insert(table, {
            'id': doc['id'],
            'name': doc['name'],
            'branch_id': doc['branch_id'],
          });
        },
      ),
      throwsA(isA<StateError>()),
    );

    final cursorAfterCrash = await db.query('sync_cursors', where: 'table_name = ?', whereArgs: ['products']);
    expect(cursorAfterCrash.first['cursor_ms'], 1000);
    final productsAfterCrash = await db.query('products');
    expect(productsAfterCrash.length, 1);

    // Retry resumes from cursor 1000 and applies page 2
    callCount = 1; // next call returns page 2
    final applied = await engine.pullTable(
      db: db,
      table: 'products',
      applyDoc: (txn, table, doc) async {
        await txn.insert(table, {
          'id': doc['id'],
          'name': doc['name'],
          'branch_id': doc['branch_id'],
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      },
    );
    expect(applied, 1);
    final cursorAfterRetry = await db.query('sync_cursors', where: 'table_name = ?', whereArgs: ['products']);
    expect(cursorAfterRetry.first['cursor_ms'], 2000);

    await db.close();
  });

  test('SyncGatewayClient: 401 refreshes token, 403 TERMINAL_REVOKED throws, and observability detects reconciliation', () async {
    final db = await _openInMemoryDb();
    final auth = _FakeAuthAdapter();

    int attempt = 0;
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        attempt++;
        if (attempt == 1) {
          return handler.reject(DioException(
            requestOptions: options,
            response: Response(requestOptions: options, statusCode: 401, data: {'error': 'EXPIRED'}),
          ));
        }
        if (attempt == 2) {
          return handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'table': 'products', 'docs': [], 'nextCursorMs': 0, 'hasMore': false},
          ));
        }
        return handler.reject(DioException(
          requestOptions: options,
          response: Response(requestOptions: options, statusCode: 403, data: {'error': 'TERMINAL_REVOKED'}),
        ));
      },
    ));

    final gateway = SyncGatewayClient(authAdapter: auth, dio: dio, baseUrl: 'https://example.com');
    final page = await gateway.pullPage(table: 'products', sinceMs: 0);
    expect(page.docs, isEmpty);
    expect(auth.refreshCount, 1);

    await expectLater(
      () => gateway.pullPage(table: 'products', sinceMs: 0),
      throwsA(isA<TerminalRevokedException>()),
    );

    // Reconciliation observability
    await db.insert('product_batches', {
      'id': 99,
      'product_id': 1,
      'stock': -3,
      'needs_reconciliation': 1,
      'branch_id': 1,
    });
    final engine = SyncEngine(gateway: gateway, authAdapter: auth);
    final snap = await engine.getObservabilitySnapshot(db);
    expect(snap.reconciliationCount, 1);
    expect(snap.state, SyncStatusState.reconciliationRequired);

    await db.close();
  });
}
