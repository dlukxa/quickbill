const { test } = require('node:test');
const assert = require('node:assert/strict');

const PROJECT_ID = process.env.GCLOUD_PROJECT || 'demo-quickbill-test';
const AUTH_URL = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1';
const FS_URL = `http://127.0.0.1:8080/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const FN_URL = `http://127.0.0.1:5001/${PROJECT_ID}/us-central1`;

async function pairTerminal(branchId = 1) {
  const email = `sync_owner_${Date.now()}_${Math.random()}@test.com`;
  const signup = await fetch(`${AUTH_URL}/accounts:signUp?key=fake-api-key`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password: 'Password123!', returnSecureToken: true }),
  });
  const owner = await signup.json();
  const deviceId = `sync-term-${Date.now()}`;

  const chRes = await fetch(`${FN_URL}/createPairingChallenge`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ deviceId, deviceName: 'Sync Terminal', platform: 'macos' }),
  });
  const { challengeId, nonce } = await chRes.json();

  await fetch(`${FN_URL}/authorizePairing`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${owner.idToken}` },
    body: JSON.stringify({ data: { challengeId, nonce, branchId } }),
  });

  const claimRes = await fetch(`${FN_URL}/claimPairingToken`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ challengeId, nonce, deviceId }),
  });
  const { customToken, shopUid } = await claimRes.json();

  const exRes = await fetch(`${AUTH_URL}/accounts:signInWithCustomToken?key=fake-api-key`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ token: customToken, returnSecureToken: true }),
  });
  const term = await exRes.json();
  return { owner, shopUid, deviceId, idToken: term.idToken };
}

test('syncPush & syncPull: auth, idempotency, offline overdraw reconciliation, tombstones, and revocation', async () => {
  const { owner, shopUid, deviceId, idToken } = await pairTerminal(1);

  // 1. Missing token rejected (401)
  const noAuth = await fetch(`${FN_URL}/syncPush`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ operations: [] }),
  });
  assert.equal(noAuth.status, 401);

  // 2. Push initial batch (stock = 6 via batch_stock_history), disallowed table, and cross-branch
  const push1 = await fetch(`${FN_URL}/syncPush`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${idToken}` },
    body: JSON.stringify({
      operations: [
        { opId: 'op-prod-1', table: 'products', recordId: '10', operation: 'INSERT', data: { name: 'Coca-Cola 1L', price: 450 } },
        { opId: 'op-batch-1', table: 'product_batches', recordId: '100', operation: 'INSERT', data: { product_id: 10, batch_number: 'B1', selling_price: 450 } },
        { opId: 'op-hist-init', table: 'batch_stock_history', recordId: '1000', operation: 'INSERT', data: { batch_id: 100, product_id: 10, quantity_change: 6, type: 'purchase' } },
        { opId: 'op-bad-table', table: 'audit_logs', recordId: '1', operation: 'INSERT', data: {} },
        { opId: 'op-cross-branch', table: 'sales', recordId: '99', operation: 'INSERT', data: { branch_id: 2, total: 100 } },
      ],
    }),
  });
  assert.equal(push1.status, 200);
  const res1 = (await push1.json()).results;
  assert.equal(res1[0].status, 'accepted');
  assert.equal(res1[1].status, 'accepted');
  assert.equal(res1[2].status, 'accepted');
  assert.equal(res1[3].status, 'rejected');
  assert.equal(res1[4].status, 'rejected');

  // 3. Duplicate opId returns 'duplicate' and does NOT double-increment stock
  const pushDup = await fetch(`${FN_URL}/syncPush`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${idToken}` },
    body: JSON.stringify({
      operations: [
        { opId: 'op-hist-init', table: 'batch_stock_history', recordId: '1000', operation: 'INSERT', data: { batch_id: 100, product_id: 10, quantity_change: 6, type: 'purchase' } },
      ],
    }),
  });
  assert.equal((await pushDup.json()).results[0].status, 'duplicate');

  // 4. Offline overdraw: Mobile (-5) + Desktop (-4) on stock=6 -> stock=-3 & needs_reconciliation=true
  const pushOverdraw = await fetch(`${FN_URL}/syncPush`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${idToken}` },
    body: JSON.stringify({
      operations: [
        { opId: 'op-sale-mob', table: 'batch_stock_history', recordId: '1001', operation: 'INSERT', data: { batch_id: 100, product_id: 10, quantity_change: -5, type: 'sale' } },
        { opId: 'op-sale-desk', table: 'batch_stock_history', recordId: '1002', operation: 'INSERT', data: { batch_id: 100, product_id: 10, quantity_change: -4, type: 'sale' } },
      ],
    }),
  });
  assert.equal(pushOverdraw.status, 200);

  const batchDocRes = await fetch(`${FS_URL}/users/${shopUid}/product_batches/100`, {
    headers: { Authorization: `Bearer ${idToken}` },
  });
  const batchDoc = await batchDocRes.json();
  assert.equal(Number(batchDoc.fields.stock.integerValue ?? batchDoc.fields.stock.doubleValue), -3);
  assert.equal(batchDoc.fields.needs_reconciliation.booleanValue, true);

  // 5. Incremental syncPull returns docs and cursor, and delivers tombstones
  await fetch(`${FN_URL}/syncPush`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${idToken}` },
    body: JSON.stringify({
      operations: [
        { opId: 'op-del-prod', table: 'products', recordId: '10', operation: 'DELETE' },
      ],
    }),
  });

  const pullRes = await fetch(`${FN_URL}/syncPull?table=products&sinceMs=0&limit=10`, {
    headers: { Authorization: `Bearer ${idToken}` },
  });
  assert.equal(pullRes.status, 200);
  const pullData = await pullRes.json();
  assert.equal(pullData.docs.length, 1);
  assert.equal(pullData.docs[0].deleted, 1);
  assert.ok(pullData.nextCursorMs > 0);

  // 6. Revoked terminal is rejected (403)
  await fetch(`${FN_URL}/revokeTerminal`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${owner.idToken}` },
    body: JSON.stringify({ data: { deviceId } }),
  });

  const pullAfterRevoke = await fetch(`${FN_URL}/syncPull?table=products&sinceMs=0`, {
    headers: { Authorization: `Bearer ${idToken}` },
  });
  assert.ok([401, 403].includes(pullAfterRevoke.status));
});
