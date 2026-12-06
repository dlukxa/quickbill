const test = require('node:test');
const assert = require('node:assert/strict');
const admin = require('firebase-admin');
const { Timestamp } = require('firebase-admin/firestore');
const { backfillShopServerUpdatedAt } = require('../scripts/backfill_server_updated_at');

const PROJECT_ID = 'demo-quickbill-test';

if (!admin.apps.length) {
  admin.initializeApp({ projectId: PROJECT_ID });
}
const db = admin.firestore();

test('backfillShopServerUpdatedAt: dry-run, ISO conversion, fallback, and idempotency', async () => {
  const shopUid = `backfill_shop_${Date.now()}`;
  const productsRef = db.collection('users').doc(shopUid).collection('products');

  // 1. Legacy doc with valid ISO updated_at
  await productsRef.doc('1').set({ id: 1, name: 'Legacy ISO', updated_at: '2026-06-01T10:00:00.000Z' });
  // 2. Legacy doc with invalid/missing updated_at
  await productsRef.doc('2').set({ id: 2, name: 'Legacy Missing', updated_at: 'not-a-date' });
  // 3. Modern doc with existing server_updated_at
  const existingTs = Timestamp.fromMillis(1700000000000);
  await productsRef.doc('3').set({ id: 3, name: 'Modern', server_updated_at: existingTs });

  // Dry-run should not write
  const dryStats = await backfillShopServerUpdatedAt(db, shopUid, { dryRun: true, pageSize: 2 });
  assert.equal(dryStats.scanned, 3);
  assert.equal(dryStats.updated, 2);
  assert.equal(dryStats.skippedExisting, 1);
  assert.equal(dryStats.fallbackUsed, 1);

  const doc1Dry = await productsRef.doc('1').get();
  assert.equal(doc1Dry.data().server_updated_at, undefined);

  // Apply backfill
  const applyStats = await backfillShopServerUpdatedAt(db, shopUid, { dryRun: false, pageSize: 2 });
  assert.equal(applyStats.updated, 2);

  const doc1 = await productsRef.doc('1').get();
  assert.equal(doc1.data().server_updated_at.toMillis(), Date.parse('2026-06-01T10:00:00.000Z'));

  const doc2 = await productsRef.doc('2').get();
  assert.ok(doc2.data().server_updated_at != null);

  const doc3 = await productsRef.doc('3').get();
  assert.equal(doc3.data().server_updated_at.toMillis(), 1700000000000);

  // Second run is idempotent (0 updates)
  const secondStats = await backfillShopServerUpdatedAt(db, shopUid, { dryRun: false });
  assert.equal(secondStats.updated, 0);
  assert.equal(secondStats.skippedExisting, 3);
});
