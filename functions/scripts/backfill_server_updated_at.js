const { FieldValue, Timestamp } = require('firebase-admin/firestore');

const BACKFILL_TABLES = [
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
];

/**
 * Idempotent, paginated backfill for `server_updated_at` on legacy Firestore docs.
 * - Never overwrites existing `server_updated_at`.
 * - Converts valid ISO `updated_at` strings to Firestore Timestamp.
 * - Falls back to `FieldValue.serverTimestamp()` when `updated_at` is missing/invalid.
 * - Never alters sales, inventory, or financial fields.
 */
async function backfillShopServerUpdatedAt(db, shopUid, { dryRun = true, pageSize = 200 } = {}) {
  const stats = { scanned: 0, updated: 0, skippedExisting: 0, fallbackUsed: 0, dryRun };

  for (const table of BACKFILL_TABLES) {
    const colRef = db.collection('users').doc(shopUid).collection(table);
    let lastDoc = null;

    while (true) {
      let q = colRef.orderBy('__name__').limit(pageSize);
      if (lastDoc) q = q.startAfter(lastDoc);
      const snap = await q.get();
      if (snap.empty) break;

      const batch = db.batch();
      let batchWrites = 0;

      for (const doc of snap.docs) {
        stats.scanned++;
        const data = doc.data();
        if (data.server_updated_at != null) {
          stats.skippedExisting++;
          continue;
        }

        let tsValue = null;
        if (typeof data.updated_at === 'string' && data.updated_at.trim().length > 0) {
          const parsed = Date.parse(data.updated_at);
          if (!Number.isNaN(parsed)) {
            tsValue = Timestamp.fromMillis(parsed);
          }
        }
        if (!tsValue) {
          tsValue = FieldValue.serverTimestamp();
          stats.fallbackUsed++;
        }

        stats.updated++;
        if (!dryRun) {
          batch.set(doc.ref, { server_updated_at: tsValue }, { merge: true });
          batchWrites++;
        }
      }

      if (!dryRun && batchWrites > 0) {
        await batch.commit();
      }

      lastDoc = snap.docs[snap.docs.length - 1];
      if (snap.docs.length < pageSize) break;
    }
  }

  return stats;
}

module.exports = { backfillShopServerUpdatedAt, BACKFILL_TABLES };

if (require.main === module) {
  const args = process.argv.slice(2);
  const projectArg = args.find((a) => a.startsWith('--project='))?.split('=')[1];
  const shopArg = args.find((a) => a.startsWith('--shop='))?.split('=')[1];
  const confirmArg = args.find((a) => a.startsWith('--confirm-project='))?.split('=')[1];
  const apply = args.includes('--apply');

  if (!projectArg || !shopArg) {
    console.error('Usage: node backfill_server_updated_at.js --project=<PROJECT_ID> --shop=<SHOP_UID> [--apply --confirm-project=<PROJECT_ID>]');
    process.exit(1);
  }
  if (apply && confirmArg !== projectArg) {
    console.error('Refusing to apply without matching --confirm-project=<PROJECT_ID>.');
    process.exit(1);
  }

  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    admin.initializeApp({ projectId: projectArg });
  }
  backfillShopServerUpdatedAt(admin.firestore(), shopArg, { dryRun: !apply })
    .then((stats) => {
      console.log(JSON.stringify({ projectId: projectArg, shopUid: shopArg, ...stats }, null, 2));
      process.exit(0);
    })
    .catch((err) => {
      console.error(err);
      process.exit(1);
    });
}
