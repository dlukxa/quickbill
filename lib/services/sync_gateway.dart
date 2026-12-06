import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:sqflite/sqflite.dart';
import '../firebase_options.dart';
import 'desktop_auth_service.dart';
import 'auth_service.dart';

/// Explicit allowlist matching `functions/index.js` SYNC_TABLE_ALLOWLIST.
const Set<String> kSyncTableAllowlist = {
  'products',
  'product_batches',
  'sales',
  'customers',
  'customer_payments',
  'expenses',
  'purchases',
  'suppliers',
  'sales_returns',
  'stock_history',
  'batch_stock_history',
  'employees',
  'branches',
  'discounts',
};

/// Dependency-safe order for pushing/pulling tables.
const List<String> kSyncTableOrder = [
  'branches',
  'employees',
  'customers',
  'suppliers',
  'products',
  'product_batches',
  'discounts',
  'purchases',
  'sales',
  'sales_returns',
  'customer_payments',
  'expenses',
  'stock_history',
  'batch_stock_history',
];

const int kMaxSyncBatchSize = 50;

enum SyncStatusState {
  synced,
  syncing,
  pending,
  offline,
  failed,
  conflict,
  reconciliationRequired,
  authenticationRequired,
  deviceRevoked,
}

class SyncObservabilitySnapshot {
  final SyncStatusState state;
  final DateTime? lastSuccessfulSync;
  final int pendingCount;
  final int failedCount;
  final int conflictCount;
  final int reconciliationCount;

  const SyncObservabilitySnapshot({
    required this.state,
    this.lastSuccessfulSync,
    this.pendingCount = 0,
    this.failedCount = 0,
    this.conflictCount = 0,
    this.reconciliationCount = 0,
  });
}

class SyncAuthRequiredException implements Exception {
  final String message;
  SyncAuthRequiredException([this.message = 'Authentication required']);
  @override
  String toString() => 'SyncAuthRequiredException: $message';
}

class TerminalRevokedException implements Exception {
  final String message;
  TerminalRevokedException([this.message = 'Terminal has been revoked']);
  @override
  String toString() => 'TerminalRevokedException: $message';
}

class SyncNetworkException implements Exception {
  final String message;
  SyncNetworkException(this.message);
  @override
  String toString() => 'SyncNetworkException: $message';
}

class SyncGatewayException implements Exception {
  final int? statusCode;
  final String code;
  SyncGatewayException(this.code, {this.statusCode});
  @override
  String toString() => 'SyncGatewayException($statusCode): $code';
}

abstract class SyncAuthAdapter {
  Future<String?> getIdToken({bool forceRefresh = false});
  Future<String?> getDeviceId();
  Future<int?> getBranchId();
}

class DesktopSyncAuthAdapter implements SyncAuthAdapter {
  final DesktopAuthService _auth;
  DesktopSyncAuthAdapter(this._auth);

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    if (_auth.state == TerminalAuthState.revoked) {
      throw TerminalRevokedException();
    }
    if (forceRefresh || !_auth.hasValidIdToken) {
      final nextState = await _auth.refreshIdToken();
      if (nextState == TerminalAuthState.revoked) {
        throw TerminalRevokedException();
      }
      if (nextState != TerminalAuthState.authenticated) {
        return null;
      }
    }
    return _auth.idToken;
  }

  @override
  Future<String?> getDeviceId() async => _auth.deviceId ?? await _auth.getOrCreateDeviceId();

  @override
  Future<int?> getBranchId() async => _auth.branchId;
}

class MobileSyncAuthAdapter implements SyncAuthAdapter {
  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async {
    final user = AuthService.instance.currentUser;
    if (user == null) return null;
    return await user.getIdToken(forceRefresh);
  }

  @override
  Future<String?> getDeviceId() async => 'mobile_${AuthService.instance.currentUser?.uid ?? 'unknown'}';

  @override
  Future<int?> getBranchId() async => null;
}

class SyncPushOpResult {
  final String? opId;
  final String status; // 'accepted' | 'duplicate' | 'rejected' | 'conflict'
  final String? error;

  SyncPushOpResult({this.opId, required this.status, this.error});

  factory SyncPushOpResult.fromJson(Map<String, dynamic> json) {
    return SyncPushOpResult(
      opId: json['opId'] as String?,
      status: (json['status'] as String?) ?? 'rejected',
      error: json['error'] as String?,
    );
  }
}

class SyncPullPage {
  final String table;
  final List<Map<String, dynamic>> docs;
  final int nextCursorMs;
  final bool hasMore;

  SyncPullPage({
    required this.table,
    required this.docs,
    required this.nextCursorMs,
    required this.hasMore,
  });
}

class SyncGatewayClient {
  final Dio _dio;
  final SyncAuthAdapter _authAdapter;
  final String _baseUrl;

  SyncGatewayClient({
    required SyncAuthAdapter authAdapter,
    Dio? dio,
    String? baseUrl,
    bool allowInsecureLocalhost = false,
  })  : _authAdapter = authAdapter,
        _baseUrl = baseUrl ??
            'https://us-central1-${DefaultFirebaseOptions.web.projectId}.cloudfunctions.net',
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
            )) {
    final uri = Uri.parse(_baseUrl);
    final isLocal = uri.host == '127.0.0.1' || uri.host == 'localhost';
    if (uri.scheme != 'https' && !(allowInsecureLocalhost && isLocal)) {
      throw ArgumentError('SyncGatewayClient requires HTTPS (got $_baseUrl)');
    }
  }

  Future<T> _withAuthRetry<T>(Future<T> Function(String token) fn) async {
    var token = await _authAdapter.getIdToken(forceRefresh: false);
    if (token == null || token.isEmpty) {
      throw SyncAuthRequiredException();
    }

    try {
      return await fn(token);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 403) {
        final err = e.response?.data is Map ? e.response?.data['error'] : null;
        if (err == 'TERMINAL_REVOKED') {
          throw TerminalRevokedException();
        }
        throw SyncGatewayException(err?.toString() ?? 'FORBIDDEN', statusCode: 403);
      }
      if (status == 401) {
        // Refresh token once and retry
        token = await _authAdapter.getIdToken(forceRefresh: true);
        if (token == null || token.isEmpty) {
          throw SyncAuthRequiredException();
        }
        try {
          return await fn(token);
        } on DioException catch (retryErr) {
          final retryStatus = retryErr.response?.statusCode;
          if (retryStatus == 403) {
            throw TerminalRevokedException();
          }
          if (retryStatus == 401) {
            throw SyncAuthRequiredException('Token rejected after refresh');
          }
          throw _mapDioError(retryErr);
        }
      }
      throw _mapDioError(e);
    }
  }

  Exception _mapDioError(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError) {
      return SyncNetworkException(e.message ?? 'Network error');
    }
    final data = e.response?.data;
    final code = data is Map ? (data['error']?.toString() ?? 'HTTP_${e.response?.statusCode}') : 'HTTP_${e.response?.statusCode}';
    return SyncGatewayException(code, statusCode: e.response?.statusCode);
  }

  Future<List<SyncPushOpResult>> pushOperations(List<Map<String, dynamic>> operations) async {
    return _withAuthRetry((token) async {
      final res = await _dio.post(
        '$_baseUrl/syncPush',
        data: {'operations': operations},
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final data = res.data as Map<String, dynamic>;
      final rawResults = (data['results'] as List<dynamic>?) ?? const [];
      return rawResults
          .map((r) => SyncPushOpResult.fromJson(Map<String, dynamic>.from(r as Map)))
          .toList();
    });
  }

  Future<SyncPullPage> pullPage({
    required String table,
    required int sinceMs,
    int limit = 50,
  }) async {
    if (!kSyncTableAllowlist.contains(table)) {
      throw ArgumentError('Disallowed sync table: $table');
    }
    return _withAuthRetry((token) async {
      final res = await _dio.get(
        '$_baseUrl/syncPull',
        queryParameters: {
          'table': table,
          'sinceMs': sinceMs,
          'limit': limit,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final data = res.data as Map<String, dynamic>;
      final docs = ((data['docs'] as List<dynamic>?) ?? const [])
          .map((d) => Map<String, dynamic>.from(d as Map))
          .toList();
      return SyncPullPage(
        table: (data['table'] as String?) ?? table,
        docs: docs,
        nextCursorMs: (data['nextCursorMs'] as num?)?.toInt() ?? sinceMs,
        hasMore: (data['hasMore'] as bool?) ?? false,
      );
    });
  }
}

/// Shared offline-first synchronization engine for both Mobile and Desktop.
class SyncEngine {
  final SyncGatewayClient _gateway;
  final SyncAuthAdapter _authAdapter;
  final Random _rng = Random();

  SyncEngine({
    required SyncGatewayClient gateway,
    required SyncAuthAdapter authAdapter,
  })  : _gateway = gateway,
        _authAdapter = authAdapter;

  /// Ensures backward-compatible sync metadata tables exist without bumping DB version.
  static Future<void> ensureSyncMetadataTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_cursors (
        table_name TEXT PRIMARY KEY,
        cursor_ms INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_op_diagnostics (
        queue_id INTEGER PRIMARY KEY,
        op_id TEXT NOT NULL,
        status TEXT NOT NULL,
        error TEXT,
        retry_count INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  /// Deterministic, stable opId derived from deviceId + sync_queue.id.
  static String buildStableOpId(String deviceId, int queueId) =>
      '${deviceId}_op_$queueId';

  /// Exponential backoff with jitter (capped at 30s).
  Duration computeBackoff(int attempt) {
    final baseMs = min(30000, 500 * (1 << min(attempt, 6)));
    final jitterMs = _rng.nextInt(250);
    return Duration(milliseconds: baseMs + jitterMs);
  }

  /// Pushes unsynced `sync_queue` entries in bounded batches (max 50).
  /// Preserves stable `opId`s across retries and records diagnostics for rejected/conflict ops.
  Future<({int accepted, int duplicate, int rejected})> pushPendingQueue({
    required Database db,
    required Future<Map<String, dynamic>?> Function(String table, int recordId) loadRecord,
  }) async {
    await ensureSyncMetadataTables(db);
    final deviceId = await _authAdapter.getDeviceId() ?? 'unknown_device';
    final branchId = await _authAdapter.getBranchId();

    int accepted = 0;
    int duplicate = 0;
    int rejected = 0;

    final pending = await db.query(
      'sync_queue',
      where: 'synced = 0',
      orderBy: 'id ASC',
      limit: kMaxSyncBatchSize,
    );
    if (pending.isEmpty) {
      return (accepted: 0, duplicate: 0, rejected: 0);
    }

    final opsPayload = <Map<String, dynamic>>[];
    final queueIdByOpId = <String, int>{};

    for (final row in pending) {
      final qId = row['id'] as int;
      final table = row['table_name'] as String;
      final recordId = row['record_id'] as int;
      final operation = row['operation'] as String;
      final opId = buildStableOpId(deviceId, qId);

      if (!kSyncTableAllowlist.contains(table)) {
        // Record diagnostic and mark as failed (synced = -1) so it doesn't block valid ops
        await _recordDiagnostic(db, qId, opId, 'rejected', 'DISALLOWED_TABLE');
        await db.update('sync_queue', {'synced': -1}, where: 'id = ?', whereArgs: [qId]);
        rejected++;
        continue;
      }

      Map<String, dynamic>? recordData;
      if (operation != 'DELETE') {
        if (row['data'] != null && (row['data'] as String).isNotEmpty) {
          try {
            recordData = Map<String, dynamic>.from(jsonDecode(row['data'] as String) as Map);
          } catch (_) {
            recordData = await loadRecord(table, recordId);
          }
        } else {
          recordData = await loadRecord(table, recordId);
        }
        if (recordData == null) {
          await _recordDiagnostic(db, qId, opId, 'rejected', 'LOCAL_RECORD_MISSING');
          await db.update('sync_queue', {'synced': -1}, where: 'id = ?', whereArgs: [qId]);
          rejected++;
          continue;
        }
        if (branchId != null && recordData['branch_id'] == null) {
          recordData['branch_id'] = branchId;
        }
      }

      queueIdByOpId[opId] = qId;
      opsPayload.add({
        'opId': opId,
        'table': table,
        'recordId': recordId,
        'operation': operation,
        if (recordData != null) 'data': recordData,
      });
    }

    if (opsPayload.isEmpty) {
      return (accepted: accepted, duplicate: duplicate, rejected: rejected);
    }

    final results = await _gateway.pushOperations(opsPayload);
    for (final res in results) {
      final qId = res.opId != null ? queueIdByOpId[res.opId!] : null;
      if (qId == null) continue;

      if (res.status == 'accepted' || res.status == 'duplicate') {
        await db.update('sync_queue', {'synced': 1}, where: 'id = ?', whereArgs: [qId]);
        await db.delete('sync_op_diagnostics', where: 'queue_id = ?', whereArgs: [qId]);
        if (res.status == 'accepted') {
          accepted++;
        } else {
          duplicate++;
        }
      } else {
        await _recordDiagnostic(db, qId, res.opId!, res.status, res.error ?? 'REJECTED');
        await db.update('sync_queue', {'synced': -1}, where: 'id = ?', whereArgs: [qId]);
        rejected++;
      }
    }

    return (accepted: accepted, duplicate: duplicate, rejected: rejected);
  }

  Future<void> _recordDiagnostic(
    Database db,
    int queueId,
    String opId,
    String status,
    String error,
  ) async {
    await db.insert(
      'sync_op_diagnostics',
      {
        'queue_id': queueId,
        'op_id': opId,
        'status': status,
        'error': error,
        'retry_count': 1,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Pulls all pages for a single table, applying each page + its cursor
  /// atomically inside a single SQLite transaction.
  Future<int> pullTable({
    required Database db,
    required String table,
    required Future<void> Function(Transaction txn, String table, Map<String, dynamic> doc) applyDoc,
    int pageLimit = 50,
  }) async {
    await ensureSyncMetadataTables(db);
    int totalApplied = 0;

    while (true) {
      final cursorRows = await db.query(
        'sync_cursors',
        where: 'table_name = ?',
        whereArgs: [table],
        limit: 1,
      );
      final sinceMs = cursorRows.isNotEmpty ? (cursorRows.first['cursor_ms'] as int) : 0;

      final page = await _gateway.pullPage(
        table: table,
        sinceMs: sinceMs,
        limit: pageLimit,
      );

      if (page.docs.isNotEmpty || page.nextCursorMs > sinceMs) {
        await db.transaction((txn) async {
          for (final doc in page.docs) {
            await applyDoc(txn, table, doc);
            totalApplied++;
          }
          await txn.insert(
            'sync_cursors',
            {
              'table_name': table,
              'cursor_ms': page.nextCursorMs,
              'updated_at': DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        });
      }

      if (!page.hasMore || page.docs.isEmpty) {
        break;
      }
    }

    return totalApplied;
  }

  /// Computes observability snapshot from SQLite `sync_queue`, `sync_op_diagnostics`,
  /// and `product_batches.needs_reconciliation` (if present).
  Future<SyncObservabilitySnapshot> getObservabilitySnapshot(
    Database db, {
    SyncStatusState? overrideState,
    DateTime? lastSuccessfulSync,
  }) async {
    await ensureSyncMetadataTables(db);
    final pendingRes = await db.rawQuery('SELECT COUNT(*) as c FROM sync_queue WHERE synced = 0');
    final failedRes = await db.rawQuery('SELECT COUNT(*) as c FROM sync_queue WHERE synced = -1');
    final conflictRes = await db.rawQuery(
      "SELECT COUNT(*) as c FROM sync_op_diagnostics WHERE status = 'conflict'",
    );
    final pendingCount = (pendingRes.first['c'] as num?)?.toInt() ?? 0;
    final failedCount = (failedRes.first['c'] as num?)?.toInt() ?? 0;
    final conflictCount = (conflictRes.first['c'] as num?)?.toInt() ?? 0;

    int reconciliationCount = 0;
    try {
      final recRes = await db.rawQuery(
        'SELECT COUNT(*) as c FROM product_batches WHERE needs_reconciliation = 1',
      );
      reconciliationCount = (recRes.first['c'] as num?)?.toInt() ?? 0;
    } catch (_) {
      // Column may not exist in older schemas
    }

    final state = overrideState ??
        (reconciliationCount > 0
            ? SyncStatusState.reconciliationRequired
            : conflictCount > 0
                ? SyncStatusState.conflict
                : failedCount > 0
                    ? SyncStatusState.failed
                    : pendingCount > 0
                        ? SyncStatusState.pending
                        : SyncStatusState.synced);

    return SyncObservabilitySnapshot(
      state: state,
      lastSuccessfulSync: lastSuccessfulSync,
      pendingCount: pendingCount,
      failedCount: failedCount,
      conflictCount: conflictCount,
      reconciliationCount: reconciliationCount,
    );
  }
}
