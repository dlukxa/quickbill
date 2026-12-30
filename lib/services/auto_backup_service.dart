import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_service.dart';
import 'startup_logger.dart';

/// Automatic once-per-day offline SQLite backup for Desktop (Windows / macOS / Linux).
/// Copies the active SQLite database into `<Documents>/QuickBill_Backups/`
/// and automatically rotates older files, keeping the most recent [maxRetainedDays].
class AutoBackupService {
  AutoBackupService._();
  static final AutoBackupService instance = AutoBackupService._();

  static const String _prefLastAutoBackupDate = 'last_auto_daily_backup_date';
  static const int maxRetainedDays = 7;

  /// Runs silently in the background on desktop startup.
  /// Returns the created backup file path if a new backup was written today,
  /// or `null` if today's backup already exists or platform is not desktop.
  Future<String?> runDailyBackupIfDue({bool force = false}) async {
    if (kIsWeb || !(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      return null;
    }

    try {
      final todayKey = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final prefs = await SharedPreferences.getInstance();
      final lastDate = prefs.getString(_prefLastAutoBackupDate);
      if (!force && lastDate == todayKey) {
        return null;
      }

      final db = await DatabaseService.instance.database;
      final dbPath = db.path;
      final dbFile = File(dbPath);
      if (!await dbFile.exists()) return null;

      final docsDir = await getApplicationDocumentsDirectory();
      final backupDir = Directory(p.join(docsDir.path, 'QuickBill_Backups'));
      if (!await backupDir.exists()) {
        await backupDir.create(recursive: true);
      }

      final targetPath = p.join(backupDir.path, 'quickbill_backup_$todayKey.db');
      final targetFile = File(targetPath);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      // Use WAL-safe VACUUM INTO so uncheckpointed -wal pages are included
      // and the backup file is compacted for minimal disk usage.
      final escapedPath = targetPath.replaceAll("'", "''");
      await db.execute("VACUUM INTO '$escapedPath'");
      await prefs.setString(_prefLastAutoBackupDate, todayKey);

      await _pruneOldBackups(backupDir, keepCount: maxRetainedDays);
      StartupLogger.log('AutoBackupService: Saved daily offline backup -> $targetPath');
      return targetPath;
    } catch (e) {
      debugPrint('AutoBackupService warning: $e');
      return null;
    }
  }

  /// Rotates backup files inside [backupDir], keeping only the newest [keepCount] `.db` files.
  static Future<int> _pruneOldBackups(Directory backupDir, {int keepCount = maxRetainedDays}) async {
    int deletedCount = 0;
    try {
      final entities = await backupDir.list().toList();
      final dbFiles = entities
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith('quickbill_backup_') && f.path.endsWith('.db'))
          .toList();

      // Filenames contain ISO YYYY-MM-DD so descending lexicographic sort = newest first
      dbFiles.sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));

      if (dbFiles.length > keepCount) {
        for (final oldFile in dbFiles.skip(keepCount)) {
          await oldFile.delete();
          deletedCount++;
        }
      }
    } catch (_) {}
    return deletedCount;
  }
}
