const { test } = require('node:test');
const assert = require('node:assert/strict');

const PROJECT_ID = process.env.GCLOUD_PROJECT || 'demo-quickbill-test';
const AUTH_URL = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1';
const FS_URL = `http://127.0.0.1:8080/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const FN_URL = `http://127.0.0.1:5001/${PROJECT_ID}/us-central1`;

async function createOwnerUser(email) {
  const res = await fetch(`${AUTH_URL}/accounts:signUp?key=fake-api-key`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, password: 'Password123!', returnSecureToken: true }),
  });
  const data = await res.json();
  assert.ok(data.idToken, `Failed to create owner: ${JSON.stringify(data)}`);
  return data;
}

async function exchangeCustomToken(customToken) {
  const res = await fetch(`${AUTH_URL}/accounts:signInWithCustomToken?key=fake-api-key`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ token: customToken, returnSecureToken: true }),
  });
  const data = await res.json();
  assert.ok(data.idToken, `Failed to exchange customToken: ${JSON.stringify(data)}`);
  return data;
}

async function callCallable(name, data, idToken) {
  const headers = { 'Content-Type': 'application/json' };
  if (idToken) headers.Authorization = `Bearer ${idToken}`;
  const res = await fetch(`${FN_URL}/${name}`, {
    method: 'POST',
    headers,
    body: JSON.stringify({ data }),
  });
  const body = await res.json();
  return { status: res.status, body };
}

test('End-to-end pairing, Firestore Rules isolation, replay/concurrent protection, and revocation', async () => {
  const owner1 = await createOwnerUser(`owner1_${Date.now()}@test.com`);
  const owner2 = await createOwnerUser(`owner2_${Date.now()}@test.com`);
  const shop1 = owner1.localId;
  const shop2 = owner2.localId;
  const deviceId = `pos-desktop-${Date.now()}`;

  // 1. Invalid deviceId rejected
  const badCh = await fetch(`${FN_URL}/createPairingChallenge`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ deviceId: 'short' }),
  });
  assert.equal(badCh.status, 400);

  // 2. Create pairing challenge
  const chRes = await fetch(`${FN_URL}/createPairingChallenge`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ deviceId, deviceName: 'Front Counter', platform: 'macos' }),
  });
  assert.equal(chRes.status, 200);
  const { challengeId, nonce } = await chRes.json();
  assert.ok(challengeId && nonce);

  // 3. Unauthenticated authorizePairing rejected
  const unauth = await callCallable('authorizePairing', { challengeId, nonce, branchId: 1 }, null);
  assert.equal(unauth.status, 401);

  // 4. Invalid nonce rejected
  const badNonce = await callCallable('authorizePairing', { challengeId, nonce: 'wrong-nonce', branchId: 1 }, owner1.idToken);
  assert.equal(badNonce.status, 403);

  // 5. Claim before authorization rejected
  const preClaim = await fetch(`${FN_URL}/claimPairingToken`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ challengeId, nonce, deviceId }),
  });
  assert.equal(preClaim.status, 409);

  // 6. Owner1 authorizes pairing for branch 1
  const authRes = await callCallable('authorizePairing', { challengeId, nonce, branchId: 1 }, owner1.idToken);
  assert.equal(authRes.status, 200);
  assert.equal(authRes.body.result.shopUid, shop1);

  // 7. Concurrent claimPairingToken: only 1 succeeds, 1 fails
  const [claim1, claim2] = await Promise.all([
    fetch(`${FN_URL}/claimPairingToken`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ challengeId, nonce, deviceId }),
    }),
    fetch(`${FN_URL}/claimPairingToken`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ challengeId, nonce, deviceId }),
    }),
  ]);
  const statuses = [claim1.status, claim2.status].sort((a, b) => a - b);
  assert.deepEqual(statuses, [200, 403]);

  const winner = claim1.status === 200 ? claim1 : claim2;
  const { customToken } = await winner.json();
  assert.ok(customToken);

  // 8. Exchange customToken for terminal ID token
  const termSession = await exchangeCustomToken(customToken);

  // 9. Terminal can write to its own shop & branch
  const writeOwn = await fetch(`${FS_URL}/users/${shop1}/products/prod1`, {
    method: 'PATCH',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${termSession.idToken}`,
    },
    body: JSON.stringify({
      fields: {
        name: { stringValue: 'Coca-Cola 1L' },
        branch_id: { integerValue: '1' },
      },
    }),
  });
  assert.equal(writeOwn.status, 200);

  // 10. Cross-branch write denied
  const writeWrongBranch = await fetch(`${FS_URL}/users/${shop1}/products/prod2`, {
    method: 'PATCH',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${termSession.idToken}`,
    },
    body: JSON.stringify({
      fields: {
        name: { stringValue: 'Other Branch Item' },
        branch_id: { integerValue: '2' },
      },
    }),
  });
  assert.equal(writeWrongBranch.status, 403);

  // 11. Cross-shop read denied
  const readOtherShop = await fetch(`${FS_URL}/users/${shop2}/products/prod1`, {
    headers: { Authorization: `Bearer ${termSession.idToken}` },
  });
  assert.equal(readOtherShop.status, 403);

  // 12. Server-only collections & legacy pc_sessions denied
  const readChallenges = await fetch(`${FS_URL}/pairing_challenges/${challengeId}`, {
    headers: { Authorization: `Bearer ${termSession.idToken}` },
  });
  assert.equal(readChallenges.status, 403);

  const readPcSessions = await fetch(`${FS_URL}/pc_sessions/sess1`, {
    headers: { Authorization: `Bearer ${termSession.idToken}` },
  });
  assert.equal(readPcSessions.status, 403);

  // 13. Owner revokes terminal -> existing ID token loses Firestore access
  const revokeRes = await callCallable('revokeTerminal', { deviceId }, owner1.idToken);
  assert.equal(revokeRes.status, 200);

  const readAfterRevoke = await fetch(`${FS_URL}/users/${shop1}/products/prod1`, {
    headers: { Authorization: `Bearer ${termSession.idToken}` },
  });
  assert.equal(readAfterRevoke.status, 403);
});
