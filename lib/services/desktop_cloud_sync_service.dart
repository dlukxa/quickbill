import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../firebase_options.dart';
import 'database_service.dart';
import 'desktop_auth_service.dart';

/// Summary of local SQLite data counts displayed before connecting to Firebase.
class LocalShopDataSummary {
  final int productsCount;
  final int salesCount;
  final int customersCount;
  final int suppliersCount;
  final int pendingQueueCount;

  const LocalShopDataSummary({
    required this.productsCount,
    required this.salesCount,
    required this.customersCount,
    required this.suppliersCount,
    required this.pendingQueueCount,
  });

  bool get hasExistingData =>
      productsCount > 0 || salesCount > 0 || customersCount > 0;
}

/// Result summary returned after a Desktop Cloud Sync operation.
class DesktopSyncResult {
  final int uploadedCount;
  final int downloadedCount;
  final DateTime completedAt;

  const DesktopSyncResult({
    required this.uploadedCount,
    required this.downloadedCount,
    required this.completedAt,
  });
}

/// Pure-HTTPS Firestore REST v1 2-way sync & full local-to-cloud uploader.
///
/// Works identically across Windows, macOS, and Linux without relying on
/// native C++ Firebase SDK plugins, using the Firebase ID token managed by
/// [DesktopAuthService] (either Owner Email/Password login or QR Terminal pairing).
class DesktopCloudSyncService {
  static final DesktopCloudSyncService instance = DesktopCloudSyncService._();

  DesktopCloudSyncService._({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 30),
                sendTimeout: const Duration(seconds: 30),
              ),
            );

  final Dio _dio;
  bool _isRunning = false;

  bool get isRunning => _isRunning;

  String get _projectId => DefaultFirebaseOptions.web.projectId;
  String get _dbRootPath => 'projects/$_projectId/databases/(default)/documents';
  String get _baseUrl => 'https://firestore.googleapis.com/v1/$_dbRootPath';

  static const String _kLastDesktopPullKeyPrefix = 'desktop_rest_last_pull_';

  /// Dependency-safe table order matching `firestore.rules` `isAllowedShopCollection`.
  static const List<String> kOrderedTables = [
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
  ];

  /// Reads quick counts of existing local SQLite data so the user can see
  /// their local data is safe before connecting to Firebase.
  Future<LocalShopDataSummary> getLocalDataSummary() async {
    final db = await DatabaseService.instance.database;

    Future<int> countActive(String table, {bool hasDeleted = true}) async {
      try {
        final sql = hasDeleted
            ? 'SELECT COUNT(*) AS c FROM $table WHERE deleted = 0'
            : 'SELECT COUNT(*) AS c FROM $table';
        final rows = await db.rawQuery(sql);
        return (rows.first['c'] as num?)?.toInt() ?? 0;
      } catch (_) {
        return 0;
      }
    }

    final products = await countActive('products');
    final sales = await countActive('sales');
    final customers = await countActive('customers');
    final suppliers = await countActive('suppliers');
    int pending = 0;
    try {
      final q = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM sync_queue WHERE synced = 0',
      );
      pending = (q.first['c'] as num?)?.toInt() ?? 0;
    } catch (_) {}

    return LocalShopDataSummary(
      productsCount: products,
      salesCount: sales,
      customersCount: customers,
      suppliersCount: suppliers,
      pendingQueueCount: pending,
    );
  }

  /// Mode 1 (Recommended when PC already has shop data):
  /// Uploads ALL local SQLite data & settings to the signed-in Firebase account
  /// first so zero local records can be overwritten, then downloads any extra
  /// cloud records whose IDs do not yet exist locally.
  Future<DesktopSyncResult> uploadAllLocalDataAndConnect({
    Map<String, dynamic>? localSettingsMap,
    void Function(String status, double progress)? onProgress,
  }) async {
    if (_isRunning) {
      throw Exception('Sync දැනටමත් ක්‍රියාත්මක වෙමින් පවතී. මදක් රැඳී සිටින්න.');
    }
    _isRunning = true;

    try {
      final auth = DesktopAuthService.instance;
      final token = await auth.getValidIdToken();
      final shopUid = auth.shopUid;
      if (token == null || shopUid == null || shopUid.isEmpty) {
        throw Exception('කරුණාකර පළමුව ඔබේ Firebase Email සහ Password මගින් Login වන්න.');
      }

      final db = await DatabaseService.instance.database;
      int totalUploaded = 0;
      int totalDownloaded = 0;

      // 1. Push store settings to users/{shopUid}/config/shop_info (non-fatal)
      if (localSettingsMap != null && localSettingsMap.isNotEmpty) {
        onProgress?.call('වෙළඳසැල් තොරතුරු Upload කරමින්...', 0.03);
        try {
          await _commitDocumentBatch(
            shopUid: shopUid,
            collection: 'config',
            docsById: {'shop_info': localSettingsMap},
          );
        } catch (e) {
          debugPrint('DesktopCloudSyncService: config/shop_info upload skipped: $e');
        }
      }

      // 2. Upload every table in dependency order using fast 200-doc :commit batches
      for (int tIdx = 0; tIdx < kOrderedTables.length; tIdx++) {
        final table = kOrderedTables[tIdx];
        final baseProgress = 0.05 + (0.70 * (tIdx / kOrderedTables.length));
        final tableSpan = 0.70 / kOrderedTables.length;

        final docsById = await _loadAllLocalTableDocs(db, table);
        if (docsById.isEmpty) continue;

        final entries = docsById.entries.toList();
        const int batchSize = 200;
        for (int i = 0; i < entries.length; i += batchSize) {
          final end = (i + batchSize < entries.length) ? i + batchSize : entries.length;
          final slice = Map<String, Map<String, dynamic>>.fromEntries(
            entries.sublist(i, end),
          );
          final frac = end / entries.length;
          onProgress?.call(
            '${_friendlyTableName(table)} Upload කරමින් ($end / ${entries.length})...',
            baseProgress + (tableSpan * frac),
          );
          await _commitDocumentBatch(
            shopUid: shopUid,
            collection: table,
            docsById: slice,
          );
          totalUploaded += slice.length;
        }

        // Mark uploaded rows as synced locally
        try {
          await db.rawUpdate('UPDATE $table SET synced = 1 WHERE synced = 0');
        } catch (_) {}
      }

      // 3. Clear pending sync_queue items that are now uploaded
      try {
        await db.rawUpdate('UPDATE sync_queue SET synced = 1 WHERE synced = 0');
        await DatabaseService.instance.purgeSyncedOperations();
      } catch (_) {}

      // 4. Pull any additional records from Cloud that do NOT exist locally yet
      for (int tIdx = 0; tIdx < kOrderedTables.length; tIdx++) {
        final table = kOrderedTables[tIdx];
        final progress = 0.76 + (0.22 * (tIdx / kOrderedTables.length));
        onProgress?.call(
          'Cloud එකේ අමතර ${_friendlyTableName(table)} පරීක්ෂා කරමින්...',
          progress,
        );
        final pulled = await _pullCollection(
          db: db,
          shopUid: shopUid,
          collection: table,
          onlyMissingLocally: true,
        );
        totalDownloaded += pulled;
      }

      await _saveLastPullTimestamp(shopUid, DateTime.now().toUtc());
      onProgress?.call('සම්පූර්ණයි!', 1.0);

      return DesktopSyncResult(
        uploadedCount: totalUploaded,
        downloadedCount: totalDownloaded,
        completedAt: DateTime.now(),
      );
    } finally {
      _isRunning = false;
    }
  }

  /// Mode 2: Everyday incremental 2-Way Sync (or full pull when `forceFullPull` is true).
  /// Pushes pending `sync_queue` changes first so local edits are never lost,
  /// then pulls remote changes from Firestore.
  Future<DesktopSyncResult> syncTwoWay({
    bool forceFullPull = false,
    void Function(String status, double progress)? onProgress,
    Future<void> Function(Map<String, dynamic> remoteSettings)? onRemoteSettings,
  }) async {
    if (_isRunning) {
      return DesktopSyncResult(
        uploadedCount: 0,
        downloadedCount: 0,
        completedAt: DateTime.now(),
      );
    }
    _isRunning = true;

    try {
      final auth = DesktopAuthService.instance;
      final token = await auth.getValidIdToken();
      final shopUid = auth.shopUid;
      if (token == null || shopUid == null || shopUid.isEmpty) {
        throw Exception('Firebase Cloud ගිණුමට Login වී නැත.');
      }

      final db = await DatabaseService.instance.database;
      int uploaded = 0;
      int downloaded = 0;

      // 1. Push pending sync_queue operations
      onProgress?.call('මේ PC එකේ නව වෙනස්කම් Upload කරමින්...', 0.10);
      uploaded += await _pushPendingSyncQueue(db, shopUid, onProgress: onProgress);

      // 2. Pull store settings (config/shop_info) if callback provided
      if (onRemoteSettings != null) {
        final remoteConfig = await _getSingleDocument(shopUid, 'config', 'shop_info');
        if (remoteConfig != null && remoteConfig.isNotEmpty) {
          await onRemoteSettings(remoteConfig);
        }
      }

      // 3. Determine whether we can do a fast delta pull or a full pull
      final prefs = await SharedPreferences.getInstance();
      final lastPullStr = forceFullPull
          ? null
          : prefs.getString('$_kLastDesktopPullKeyPrefix$shopUid');
      final DateTime? sinceUtc =
          lastPullStr != null ? DateTime.tryParse(lastPullStr) : null;
      final syncStartedUtc = DateTime.now().toUtc();

      for (int tIdx = 0; tIdx < kOrderedTables.length; tIdx++) {
        final table = kOrderedTables[tIdx];
        final progress = 0.30 + (0.68 * (tIdx / kOrderedTables.length));
        onProgress?.call(
          'Cloud එකෙන් ${_friendlyTableName(table)} ලබාගනිමින්...',
          progress,
        );
        final count = await _pullCollection(
          db: db,
          shopUid: shopUid,
          collection: table,
          onlyMissingLocally: false,
          sinceUtc: sinceUtc?.subtract(const Duration(minutes: 5)),
        );
        downloaded += count;
      }

      await _saveLastPullTimestamp(shopUid, syncStartedUtc);
      onProgress?.call('Sync සාර්ථකයි!', 1.0);

      return DesktopSyncResult(
        uploadedCount: uploaded,
        downloadedCount: downloaded,
        completedAt: DateTime.now(),
      );
    } finally {
      _isRunning = false;
    }
  }

  /// Pushes store settings map to `users/{shopUid}/config/shop_info`.
  Future<void> pushShopSettings(Map<String, dynamic> settingsMap) async {
    final auth = DesktopAuthService.instance;
    if (!auth.isConnected) return;
    final token = await auth.getValidIdToken();
    final shopUid = auth.shopUid;
    if (token == null || shopUid == null) return;

    await _commitDocumentBatch(
      shopUid: shopUid,
      collection: 'config',
      docsById: {'shop_info': settingsMap},
    );
  }

  Future<void> _saveLastPullTimestamp(String shopUid, DateTime utc) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_kLastDesktopPullKeyPrefix$shopUid',
      utc.toIso8601String(),
    );
  }

  // ─── Queue & Table Loaders ──────────────────────────────────────────────────

  Future<int> _pushPendingSyncQueue(
    Database db,
    String shopUid, {
    void Function(String status, double progress)? onProgress,
  }) async {
    final ops = await DatabaseService.instance.getUnsyncedOperations();
    if (ops.isEmpty) return 0;

    const allowedSet = {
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
      'employee_shifts',
      'branches',
      'discounts',
    };

    // Group latest state per (table, recordId) so multiple edits to the same
    // product coalesce into one clean write, while recording all queue op IDs.
    final Map<String, Map<String, Map<String, dynamic>>> groupedDocs = {};
    final List<int> processedQueueIds = [];
    final Set<int> touchedProductIds = {};
    final Set<int> touchedBatchIds = {};

    for (final op in ops) {
      final queueId = op['id'] as int;
      final table = op['table_name'] as String;
      final recordId = op['record_id'] as int;
      final operation = op['operation'] as String;

      if (!allowedSet.contains(table)) {
        processedQueueIds.add(queueId);
        continue;
      }

      if (operation == 'DELETE') {
        final payload = <String, dynamic>{
          'id': recordId,
          'deleted': 1,
          'synced': 1,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        };
        if (table == 'employees') {
          payload['status'] = 'inactive';
        }
        groupedDocs.putIfAbsent(table, () => {})[recordId.toString()] = payload;
        processedQueueIds.add(queueId);
        continue;
      }

      final doc = await _loadSingleLocalRecord(db, table, recordId);
      if (doc != null) {
        doc['synced'] = 1;
        groupedDocs.putIfAbsent(table, () => {})[recordId.toString()] = doc;
        if (table == 'stock_history' && doc['product_id'] is int) {
          touchedProductIds.add(doc['product_id'] as int);
        } else if (table == 'batch_stock_history' && doc['batch_id'] is int) {
          touchedBatchIds.add(doc['batch_id'] as int);
        }
      }
      processedQueueIds.add(queueId);
    }

    // Ensure any product or batch whose stock changed via stock_history also
    // pushes its current authoritative stock projection to Firestore.
    for (final pid in touchedProductIds) {
      final pDoc = await _loadSingleLocalRecord(db, 'products', pid);
      if (pDoc != null) {
        pDoc['synced'] = 1;
        groupedDocs.putIfAbsent('products', () => {})[pid.toString()] = pDoc;
      }
    }
    for (final bid in touchedBatchIds) {
      final bDoc = await _loadSingleLocalRecord(db, 'product_batches', bid);
      if (bDoc != null) {
        bDoc['synced'] = 1;
        groupedDocs.putIfAbsent('product_batches', () => {})[bid.toString()] = bDoc;
      }
    }

    int uploaded = 0;
    int tableStep = 0;
    for (final entry in groupedDocs.entries) {
      tableStep++;
      final table = entry.key;
      final docs = entry.value.entries.toList();
      const batchSize = 200;
      for (int i = 0; i < docs.length; i += batchSize) {
        final end = (i + batchSize < docs.length) ? i + batchSize : docs.length;
        final slice = Map<String, Map<String, dynamic>>.fromEntries(
          docs.sublist(i, end),
        );
        onProgress?.call(
          '${_friendlyTableName(table)} Upload කරමින් ($end/${docs.length})...',
          0.10 + (0.18 * (tableStep / groupedDocs.length)),
        );
        await _commitDocumentBatch(
          shopUid: shopUid,
          collection: table,
          docsById: slice,
        );
        uploaded += slice.length;
      }
    }

    // Mark processed queue rows synced in chunks
    const int idChunk = 400;
    for (int i = 0; i < processedQueueIds.length; i += idChunk) {
      final end = (i + idChunk < processedQueueIds.length)
          ? i + idChunk
          : processedQueueIds.length;
      final ids = processedQueueIds.sublist(i, end);
      final placeholders = List.filled(ids.length, '?').join(',');
      await db.rawUpdate(
        'UPDATE sync_queue SET synced = 1 WHERE id IN ($placeholders)',
        ids,
      );
    }
    try {
      await DatabaseService.instance.purgeSyncedOperations();
    } catch (_) {}

    return uploaded;
  }

  Future<Map<String, dynamic>?> _loadSingleLocalRecord(
    Database db,
    String table,
    int id,
  ) async {
    final rows = await db.query(table, where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    final map = Map<String, dynamic>.from(rows.first);

    if (table == 'sales') {
      final items = await db.query('sale_items', where: 'sale_id = ?', whereArgs: [id]);
      map['items'] = items.map((e) => Map<String, dynamic>.from(e)).toList();
    } else if (table == 'purchases') {
      final items = await db.query('purchase_items', where: 'purchase_id = ?', whereArgs: [id]);
      map['items'] = items.map((e) => Map<String, dynamic>.from(e)).toList();
    } else if (table == 'sales_returns') {
      final items = await db.query('sales_return_items', where: 'return_id = ?', whereArgs: [id]);
      map['items'] = items.map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return map;
  }

  Future<Map<String, Map<String, dynamic>>> _loadAllLocalTableDocs(
    Database db,
    String table,
  ) async {
    List<Map<String, dynamic>> rows;
    try {
      rows = await db.query(table);
    } catch (_) {
      return {};
    }
    if (rows.isEmpty) return {};

    Map<int, List<Map<String, dynamic>>> childItemsByParent = {};
    if (table == 'sales') {
      final allItems = await db.query('sale_items');
      for (final item in allItems) {
        final pid = item['sale_id'] as int?;
        if (pid != null) {
          childItemsByParent.putIfAbsent(pid, () => []).add(Map<String, dynamic>.from(item));
        }
      }
    } else if (table == 'purchases') {
      final allItems = await db.query('purchase_items');
      for (final item in allItems) {
        final pid = item['purchase_id'] as int?;
        if (pid != null) {
          childItemsByParent.putIfAbsent(pid, () => []).add(Map<String, dynamic>.from(item));
        }
      }
    } else if (table == 'sales_returns') {
      final allItems = await db.query('sales_return_items');
      for (final item in allItems) {
        final pid = item['return_id'] as int?;
        if (pid != null) {
          childItemsByParent.putIfAbsent(pid, () => []).add(Map<String, dynamic>.from(item));
        }
      }
    }

    final Map<String, Map<String, dynamic>> out = {};
    for (final raw in rows) {
      final id = raw['id'];
      if (id == null) continue;
      final map = Map<String, dynamic>.from(raw);
      map['synced'] = 1;
      if (table == 'sales' || table == 'purchases' || table == 'sales_returns') {
        map['items'] = childItemsByParent[id as int] ?? const [];
      }
      out[id.toString()] = map;
    }
    return out;
  }

  // ─── Firestore REST Pull & Batch Commit ─────────────────────────────────────

  Future<Options> _authorizedOptions({bool forceRefresh = false}) async {
    final token = await DesktopAuthService.instance.getValidIdToken(
      forceRefresh: forceRefresh,
    );
    if (token == null) {
      throw Exception('Firebase session expired. Please sign in again.');
    }
    return Options(
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
    );
  }

  Future<Response<dynamic>> _authedRequest(
    Future<Response<dynamic>> Function(Options opts) call, {
    String? contextLabel,
  }) async {
    try {
      final opts = await _authorizedOptions();
      return await call(opts);
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        try {
          final retryOpts = await _authorizedOptions(forceRefresh: true);
          return await call(retryOpts);
        } on DioException catch (retryErr) {
          throw _formatFirestoreDioError(retryErr, contextLabel: contextLabel);
        }
      }
      throw _formatFirestoreDioError(e, contextLabel: contextLabel);
    }
  }

  Exception _formatFirestoreDioError(DioException e, {String? contextLabel}) {
    final status = e.response?.statusCode;
    final raw = e.response?.data;
    String detail = e.message ?? 'Unknown error';
    if (raw is Map && raw['error'] is Map) {
      final errMap = raw['error'] as Map;
      final code = errMap['status'] ?? status;
      final msg = errMap['message'] ?? '';
      detail = '$code: $msg';
    } else if (raw is List && raw.isNotEmpty && raw.first is Map && raw.first['error'] is Map) {
      final errMap = raw.first['error'] as Map;
      final code = errMap['status'] ?? status;
      final msg = errMap['message'] ?? '';
      detail = '$code: $msg';
    } else if (raw != null && raw.toString().isNotEmpty) {
      detail = raw.toString();
    }
    final where = contextLabel != null ? ' [$contextLabel]' : '';
    debugPrint('Firestore REST Error$where (HTTP $status): $detail');
    return Exception('Cloud Sync දෝෂයක්$where (HTTP $status): $detail');
  }

  /// Commits up to 200 documents in a single Firestore REST `:commit` HTTP call
  /// with merge semantics (`updateMask.fieldPaths` + `SERVER_TIMESTAMP`).
  Future<void> _commitDocumentBatch({
    required String shopUid,
    required String collection,
    required Map<String, Map<String, dynamic>> docsById,
  }) async {
    if (docsById.isEmpty) return;

    final List<Map<String, dynamic>> writes = [];
    for (final entry in docsById.entries) {
      final docId = entry.key;
      final data = Map<String, dynamic>.from(entry.value);
      data.remove('server_timestamp');

      final docPath = '$_dbRootPath/users/$shopUid/$collection/$docId';
      final fields = _encodeMapFields(data);
      final fieldPaths = fields.keys.map(_quoteFieldPath).toList();

      writes.add({
        'update': {
          'name': docPath,
          'fields': fields,
        },
        'updateMask': {
          'fieldPaths': fieldPaths,
        },
        'updateTransforms': [
          {
            'fieldPath': 'server_timestamp',
            'setToServerValue': 'REQUEST_TIME',
          },
        ],
      });
    }

    await _authedRequest(
      (opts) => _dio.post(
        '$_baseUrl:commit',
        data: {'writes': writes},
        options: opts,
      ),
      contextLabel: 'commit/$collection',
    );
  }

  Future<Map<String, dynamic>?> _getSingleDocument(
    String shopUid,
    String collection,
    String docId,
  ) async {
    try {
      final res = await _authedRequest(
        (opts) => _dio.get(
          '$_baseUrl/users/$shopUid/$collection/$docId',
          options: opts,
        ),
      );
      final body = res.data;
      if (body is Map<String, dynamic>) {
        return _decodeFirestoreDocument(body);
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      debugPrint('DesktopCloudSyncService getSingleDocument($collection/$docId) error: $e');
    } catch (e) {
      debugPrint('DesktopCloudSyncService getSingleDocument error: $e');
    }
    return null;
  }

  Future<int> _pullCollection({
    required Database db,
    required String shopUid,
    required String collection,
    required bool onlyMissingLocally,
    DateTime? sinceUtc,
  }) async {
    List<Map<String, dynamic>> remoteDocs = [];

    if (sinceUtc != null && !onlyMissingLocally) {
      // Fast delta query using single-field index on `updated_at`
      remoteDocs = await _queryCollectionDelta(
        shopUid: shopUid,
        collection: collection,
        sinceIso: sinceUtc.toIso8601String(),
      );
    } else {
      remoteDocs = await _listAllCollectionDocuments(
        shopUid: shopUid,
        collection: collection,
      );
    }

    if (remoteDocs.isEmpty) return 0;

    Set<int> existingLocalIds = {};
    if (onlyMissingLocally) {
      try {
        final rows = await db.query(collection, columns: ['id']);
        for (final r in rows) {
          final id = r['id'];
          if (id is int) existingLocalIds.add(id);
        }
      } catch (_) {}
    }

    int appliedCount = 0;
    const int chunkSize = 100;
    for (int i = 0; i < remoteDocs.length; i += chunkSize) {
      final end = (i + chunkSize < remoteDocs.length) ? i + chunkSize : remoteDocs.length;
      final chunk = remoteDocs.sublist(i, end);

      await db.transaction((txn) async {
        for (final doc in chunk) {
          final rawId = doc['id'];
          final intId = rawId is int ? rawId : int.tryParse('$rawId');
          if (intId == null) continue;
          doc['id'] = intId;

          if (onlyMissingLocally && existingLocalIds.contains(intId)) {
            continue;
          }

          await DatabaseService.instance.restoreRecord(
            collection,
            doc,
            executor: txn,
          );
          appliedCount++;
        }
      });

      // Yield briefly between 100-row chunks so POS UI stays 60fps smooth
      await Future.delayed(const Duration(milliseconds: 20));
    }

    return appliedCount;
  }

  Future<List<Map<String, dynamic>>> _listAllCollectionDocuments({
    required String shopUid,
    required String collection,
  }) async {
    final List<Map<String, dynamic>> docs = [];
    String? pageToken;

    do {
      final queryParams = <String, dynamic>{
        'pageSize': 300,
        if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final res = await _authedRequest(
        (opts) => _dio.get(
          '$_baseUrl/users/$shopUid/$collection',
          queryParameters: queryParams,
          options: opts,
        ),
        contextLabel: 'list/$collection',
      );

      final data = res.data;
      if (data is! Map<String, dynamic>) break;

      final rawDocs = data['documents'];
      if (rawDocs is List) {
        for (final raw in rawDocs) {
          if (raw is Map<String, dynamic>) {
            docs.add(_decodeFirestoreDocument(raw));
          }
        }
      }
      pageToken = data['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);

    return docs;
  }

  Future<List<Map<String, dynamic>>> _queryCollectionDelta({
    required String shopUid,
    required String collection,
    required String sinceIso,
  }) async {
    final res = await _authedRequest(
      (opts) => _dio.post(
        '$_baseUrl/users/$shopUid:runQuery',
        data: {
          'structuredQuery': {
            'from': [
              {'collectionId': collection},
            ],
            'where': {
              'fieldFilter': {
                'field': {'fieldPath': 'updated_at'},
                'op': 'GREATER_THAN',
                'value': {'stringValue': sinceIso},
              },
            },
          },
        },
        options: opts,
      ),
      contextLabel: 'query/$collection',
    );

    final List<Map<String, dynamic>> docs = [];
    final body = res.data;
    if (body is List) {
      for (final row in body) {
        if (row is Map<String, dynamic> && row['document'] is Map<String, dynamic>) {
          docs.add(_decodeFirestoreDocument(row['document'] as Map<String, dynamic>));
        }
      }
    }
    return docs;
  }

  // ─── Firestore REST Value Codec ─────────────────────────────────────────────

  static final RegExp _simpleFieldPath = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$');

  String _quoteFieldPath(String key) {
    if (_simpleFieldPath.hasMatch(key)) return key;
    return '`${key.replaceAll('`', r'\`')}`';
  }

  Map<String, Map<String, dynamic>> _encodeMapFields(Map<String, dynamic> map) {
    final out = <String, Map<String, dynamic>>{};
    map.forEach((key, value) {
      out[key] = _encodeValue(value);
    });
    return out;
  }

  Map<String, dynamic> _encodeValue(dynamic value) {
    if (value == null) return const {'nullValue': null};
    if (value is bool) return {'booleanValue': value};
    if (value is int) return {'integerValue': value.toString()};
    if (value is double) {
      if (value.isNaN || value.isInfinite) return {'doubleValue': 0.0};
      return {'doubleValue': value};
    }
    if (value is num) return {'doubleValue': value.toDouble()};
    if (value is DateTime) {
      return {'timestampValue': value.toUtc().toIso8601String()};
    }
    if (value is String) return {'stringValue': value};
    if (value is List) {
      return {
        'arrayValue': {
          'values': value.map(_encodeValue).toList(),
        },
      };
    }
    if (value is Map) {
      final casted = <String, dynamic>{};
      value.forEach((k, v) => casted[k.toString()] = v);
      return {
        'mapValue': {
          'fields': _encodeMapFields(casted),
        },
      };
    }
    return {'stringValue': value.toString()};
  }

  Map<String, dynamic> _decodeFirestoreDocument(Map<String, dynamic> rawDoc) {
    final out = <String, dynamic>{};
    final fields = rawDoc['fields'];
    if (fields is Map<String, dynamic>) {
      fields.forEach((key, rawVal) {
        if (rawVal is Map<String, dynamic>) {
          out[key] = _decodeValue(rawVal);
        }
      });
    }
    final name = rawDoc['name'] as String?;
    if (name != null && !out.containsKey('id')) {
      final docId = name.split('/').last;
      out['id'] = int.tryParse(docId) ?? docId;
    }
    return out;
  }

  dynamic _decodeValue(Map<String, dynamic> rawVal) {
    if (rawVal.containsKey('nullValue')) return null;
    if (rawVal.containsKey('booleanValue')) return rawVal['booleanValue'] as bool?;
    if (rawVal.containsKey('integerValue')) {
      final v = rawVal['integerValue'];
      return v is int ? v : int.tryParse('$v') ?? 0;
    }
    if (rawVal.containsKey('doubleValue')) {
      final v = rawVal['doubleValue'];
      return v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0;
    }
    if (rawVal.containsKey('stringValue')) return rawVal['stringValue'] as String?;
    if (rawVal.containsKey('timestampValue')) {
      return rawVal['timestampValue'] as String?;
    }
    if (rawVal.containsKey('arrayValue')) {
      final arr = rawVal['arrayValue'];
      if (arr is Map<String, dynamic> && arr['values'] is List) {
        return (arr['values'] as List)
            .whereType<Map<String, dynamic>>()
            .map(_decodeValue)
            .toList();
      }
      return <dynamic>[];
    }
    if (rawVal.containsKey('mapValue')) {
      final m = rawVal['mapValue'];
      if (m is Map<String, dynamic> && m['fields'] is Map<String, dynamic>) {
        final decoded = <String, dynamic>{};
        (m['fields'] as Map<String, dynamic>).forEach((k, v) {
          if (v is Map<String, dynamic>) {
            decoded[k] = _decodeValue(v);
          }
        });
        return decoded;
      }
      return <String, dynamic>{};
    }
    return null;
  }

  String _friendlyTableName(String table) {
    switch (table) {
      case 'branches':
        return 'ශාඛා (Branches)';
      case 'employees':
        return 'කාර්ය මණ්ඩලය (Staff)';
      case 'customers':
        return 'පාරිභෝගිකයින් (Customers)';
      case 'suppliers':
        return 'සැපයුම්කරුවන් (Suppliers)';
      case 'products':
        return 'භාණ්ඩ (Products)';
      case 'product_batches':
        return 'තොග කාණ්ඩ (Batches)';
      case 'discounts':
        return 'වට්ටම් (Discounts)';
      case 'purchases':
        return 'මිලදී ගැනීම් (Purchases)';
      case 'sales':
        return 'බිල්පත් (Sales)';
      case 'sales_returns':
        return 'ආපසු ගැනීම් (Returns)';
      case 'customer_payments':
        return 'ණය ගෙවීම් (Payments)';
      case 'expenses':
        return 'වියදම් (Expenses)';
      default:
        return table;
    }
  }
}
