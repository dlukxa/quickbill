import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../services/sync_gateway.dart';
import '../services/sync_service.dart';

class DesktopSyncStatusBadge extends ConsumerWidget {
  const DesktopSyncStatusBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap = ref.watch(syncObservabilityProvider);
    final isSyncing = snap.state == SyncStatusState.syncing;
    final (label, color, icon) = switch (snap.state) {
      SyncStatusState.synced => ('Synced', Colors.green, Icons.cloud_done_outlined),
      SyncStatusState.syncing => (
          snap.pendingCount > 0 ? 'Syncing DB (${snap.pendingCount})…' : 'Syncing DB…',
          Colors.blue,
          Icons.sync,
        ),
      SyncStatusState.pending => ('Pending (${snap.pendingCount})', Colors.orange, Icons.cloud_upload_outlined),
      SyncStatusState.offline => ('Offline', Colors.grey, Icons.cloud_off_outlined),
      SyncStatusState.failed => ('Failed (${snap.failedCount})', Colors.red, Icons.error_outline),
      SyncStatusState.conflict => ('Conflict (${snap.conflictCount})', Colors.deepOrange, Icons.warning_amber_rounded),
      SyncStatusState.reconciliationRequired => (
          'Reconcile (${snap.reconciliationCount})',
          Colors.amber.shade800,
          Icons.inventory_2_outlined,
        ),
      SyncStatusState.authenticationRequired => ('Auth Required', Colors.redAccent, Icons.lock_outline),
      SyncStatusState.deviceRevoked => ('Device Revoked', Colors.red.shade900, Icons.block),
    };

    final lastSyncText = snap.lastSuccessfulSync != null
        ? 'Last sync: ${DateFormat.Hm().format(snap.lastSuccessfulSync!)}'
        : 'Not synced yet';

    return Tooltip(
      message: '$lastSyncText • Pending: ${snap.pendingCount} • Failed: ${snap.failedCount} • Conflicts: ${snap.conflictCount} • Reconcile: ${snap.reconciliationCount}',
      child: InkWell(
        onTap: snap.state == SyncStatusState.syncing
            ? null
            : () => ref.read(syncServiceProvider).runDesktopSyncCycle(),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isSyncing)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: color,
                  ),
                )
              else
                Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
