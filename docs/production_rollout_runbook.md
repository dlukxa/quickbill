# QuickBill – Production Migration Runbook & Staged Rollout Plan

## 1. Pre-Migration Backup & Project Verification
1. Verify active Firebase project (`firebase use`) matches the target production project.
2. Export Firestore before any writes:
   `gcloud firestore export gs://<BACKUP_BUCKET>/pre-sync-migration-$(date +%Y%m%d-%H%M%S)`
3. Confirm `ENABLE_MOBILE_SYNC_ENGINE` and `ENABLE_DESKTOP_SYNC` remain `false` in default builds.

## 2. Legacy `server_updated_at` Backfill Procedure
Script: `functions/scripts/backfill_server_updated_at.js` (uses Application Default Credentials; no embedded keys).
1. **Dry-run** (default, zero writes):
   `node functions/scripts/backfill_server_updated_at.js --project=<PROJECT_ID> --shop=<SHOP_UID>`
2. Review output counts: `scanned`, `updated`, `skippedExisting`, `fallbackUsed`.
3. **Apply** (requires explicit `--apply` and matching `--confirm-project`):
   `node functions/scripts/backfill_server_updated_at.js --project=<PROJECT_ID> --shop=<SHOP_UID> --apply --confirm-project=<PROJECT_ID>`
4. **Idempotency check**: Re-run with `--apply --confirm-project=<PROJECT_ID>` and confirm `updated: 0`.
5. **Recovery**: If an unexpected issue occurs, restore from the pre-migration `gcloud firestore export` bucket.

## 3. Staged Feature-Flag Build Commands
- **Production Default (SyncEngine disabled)**:
  - Mobile: `flutter build appbundle --release`
  - Desktop: `flutter build macos --release` / `flutter build windows --release`
- **Staging / Pilot Enablement**:
  - Mobile: `flutter build apk --release --dart-define=ENABLE_MOBILE_SYNC_ENGINE=true`
  - Desktop: `flutter build macos --debug --dart-define=ENABLE_DESKTOP_SYNC=true` (or `windows --release`)

## 4. Pilot Testing Plan (1 Shop, 1 Branch, 1 Android + 1 Desktop)
1. Pair Desktop terminal via QR (`createPairingChallenge` → `authorizePairing` → `claimPairingToken`).
2. Test product creation, batch receiving, mobile sale, desktop sale, return, purchase.
3. Test offline sales on both devices (`6 - 5 - 4 = -3`), reconnect, and verify both sales preserved + `needs_reconciliation` flagged.
4. Test `revokeTerminal` and confirm immediate `401`/`403` rejection on Desktop.
5. **Rollback**: Set flags back to `false` (or revert to previous build) and revoke pilot terminal if needed.

## 5. Production Release Checklist
- [ ] Cloud Functions (`syncPush`, `syncPull`, pairing functions) deployed.
- [ ] `firestore.rules` deployed and verified.
- [ ] Pre-migration Firestore backup completed.
- [ ] `backfill_server_updated_at.js` dry-run + apply + idempotency verified.
- [ ] Windows CI build green in `.github/workflows/desktop_ci.yml`.
- [ ] Pilot shop sign-off completed.
