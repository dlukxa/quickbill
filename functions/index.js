const functions = require('firebase-functions');
const admin = require('firebase-admin');
const { FieldValue, Timestamp } = require('firebase-admin/firestore');
const crypto = require('crypto');
const { google } = require('googleapis');

admin.initializeApp();
const db = admin.firestore();

const PACKAGE_NAME = 'lk.unio.quickbillpos';
const SUBSCRIPTION_PRODUCT_ID = 'quickbill_premium_monthly';

// Initialize Google Play Developer API Client with Service Account
async function getPlayBillingClient() {
  const auth = new google.auth.GoogleAuth({
    scopes: ['https://www.googleapis.com/auth/androidpublisher'],
  });
  return google.androidpublisher({
    version: 'v3',
    auth: await auth.getClient(),
  });
}

/**
 * Callable Function: Verify a Google Play Subscription purchase token
 */
exports.verifyGooglePlaySubscription = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'User must be authenticated.');
  }

  const { purchaseToken, productId, shopUid } = data;
  const targetShopUid = shopUid || context.auth.uid;

  if (!purchaseToken) {
    throw new functions.https.HttpsError('invalid-argument', 'Missing purchaseToken.');
  }

  try {
    const playClient = await getPlayBillingClient();

    // Query Google Play Developer API Subscriptions v2
    const res = await playClient.purchases.subscriptionsv2.get({
      packageName: PACKAGE_NAME,
      token: purchaseToken,
    });

    const subData = res.data;
    const subscriptionState = subData.subscriptionState;
    // SUBSCRIPTION_STATE_PENDING: 1, SUBSCRIPTION_STATE_ACTIVE: 2, SUBSCRIPTION_STATE_PAUSED: 3,
    // SUBSCRIPTION_STATE_IN_GRACE_PERIOD: 4, SUBSCRIPTION_STATE_ON_HOLD: 5, SUBSCRIPTION_STATE_CANCELED: 6, SUBSCRIPTION_STATE_EXPIRED: 7

    let status = 'expired';
    let isTrial = false;
    let isAutoRenewing = true;

    if (subscriptionState === 'SUBSCRIPTION_STATE_ACTIVE') {
      status = 'active';
    } else if (subscriptionState === 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD') {
      status = 'inGracePeriod';
    } else if (subscriptionState === 'SUBSCRIPTION_STATE_CANCELED') {
      status = 'cancelled';
      isAutoRenewing = false;
    } else if (subscriptionState === 'SUBSCRIPTION_STATE_PAUSED' || subscriptionState === 'SUBSCRIPTION_STATE_ON_HOLD') {
      status = 'paused';
    } else {
      status = 'expired';
    }

    // Extract line item & expiry
    let expiryDate = null;
    if (subData.lineItems && subData.lineItems.length > 0) {
      const lineItem = subData.lineItems[0];
      if (lineItem.expiryTime) {
        expiryDate = lineItem.expiryTime;
      }
      if (lineItem.offerDetails && lineItem.offerDetails.offerTags) {
        isTrial = lineItem.offerDetails.offerTags.includes('trial') || lineItem.offerDetails.offerTags.includes('free-trial');
      }
    }

    // Acknowledge subscription if not yet acknowledged
    if (subData.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_PENDING') {
      await playClient.purchases.subscriptions.acknowledge({
        packageName: PACKAGE_NAME,
        subscriptionId: productId || SUBSCRIPTION_PRODUCT_ID,
        token: purchaseToken,
      });
    }

    // Write verified entitlement state to Firestore
    const subscriptionPayload = {
      productId: productId || SUBSCRIPTION_PRODUCT_ID,
      basePlanId: 'monthly-base-plan',
      planTier: 'premium',
      status: status,
      isTrial: isTrial,
      isAutoRenewing: isAutoRenewing,
      expiryDate: expiryDate,
      purchaseToken: purchaseToken,
      platform: 'google_play',
      lastVerifiedAt: admin.firestore.FieldValue.serverTimestamp(),
    };

    await db.collection('users').doc(targetShopUid).set({
      subscription: subscriptionPayload,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    return {
      success: true,
      status: status,
      expiryDate: expiryDate,
      isTrial: isTrial,
    };
  } catch (error) {
    console.error('Google Play Verification Error:', error);
    throw new functions.https.HttpsError('internal', `Verification failed: ${error.message}`);
  }
});

/**
 * Pub/Sub Trigger: Real-Time Developer Notifications (RTDN) from Google Play
 * Automatically syncs renewals, cancellations, grace periods, and expirations in background
 */
exports.googlePlayBillingWebhook = functions.pubsub.topic('play-billing-notifications').onPublish(async (message) => {
  const messageData = message.data ? Buffer.from(message.data, 'base64').toString() : null;
  if (!messageData) return;

  const event = JSON.parse(messageData);
  const subNotification = event.subscriptionNotification;
  if (!subNotification) return;

  const { notificationType, purchaseToken, subscriptionId } = subNotification;
  console.log(`Received RTDN Notification: Type ${notificationType}, Sub: ${subscriptionId}`);

  try {
    // Look up shop by purchaseToken
    const snapshot = await db.collection('users')
      .where('subscription.purchaseToken', '==', purchaseToken)
      .limit(1)
      .get();

    if (snapshot.empty) {
      console.warn(`No user found for token: ${purchaseToken}`);
      return;
    }

    const userDoc = snapshot.docs[0];
    const shopUid = userDoc.id;

    const playClient = await getPlayBillingClient();
    const res = await playClient.purchases.subscriptionsv2.get({
      packageName: PACKAGE_NAME,
      token: purchaseToken,
    });

    const subData = res.data;
    let status = 'active';
    let isAutoRenewing = true;
    let expiryDate = null;

    if (subData.lineItems && subData.lineItems.length > 0) {
      expiryDate = subData.lineItems[0].expiryTime;
    }

    // Google Play RTDN Notification Types:
    // 1: RECOVERED, 2: RENEWED, 3: CANCELED, 4: PURCHASED, 5: ON_HOLD, 6: IN_GRACE_PERIOD,
    // 7: RESTARTED, 8: PRICE_CHANGE_CONFIRMED, 9: DEFERRED, 10: PAUSED, 12: REVOKED, 13: EXPIRED
    switch (notificationType) {
      case 2: // RENEWED
        status = 'active';
        break;
      case 3: // CANCELED
        status = 'cancelled';
        isAutoRenewing = false;
        break;
      case 5: // ON_HOLD
      case 10: // PAUSED
        status = 'paused';
        break;
      case 6: // IN_GRACE_PERIOD
        status = 'inGracePeriod';
        break;
      case 12: // REVOKED
      case 13: // EXPIRED
        status = 'expired';
        break;
      default:
        status = subData.subscriptionState === 'SUBSCRIPTION_STATE_ACTIVE' ? 'active' : 'expired';
    }

    await db.collection('users').doc(shopUid).update({
      'subscription.status': status,
      'subscription.isAutoRenewing': isAutoRenewing,
      'subscription.expiryDate': expiryDate,
      'subscription.lastVerifiedAt': admin.firestore.FieldValue.serverTimestamp(),
      'updatedAt': admin.firestore.FieldValue.serverTimestamp(),
    });

    console.log(`Updated subscription for shop ${shopUid} to status ${status}`);
  } catch (error) {
    console.error('Error processing RTDN notification:', error);
  }
});


// ==================== SECURE TERMINAL PAIRING & AUTH (PHASE A) ====================

const PAIRING_TTL_MS = 5 * 60 * 1000; // 5 minutes

function hashNonce(nonce) {
  return crypto.createHash('sha256').update(String(nonce)).digest('hex');
}

function verifyNonceHash(expectedHex, nonce) {
  const actualHex = hashNonce(nonce);
  const a = Buffer.from(expectedHex, 'hex');
  const b = Buffer.from(actualHex, 'hex');
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

async function writeAuditLog(shopUid, action, details) {
  await db.collection('users').doc(shopUid).collection('audit_logs').add({
    action,
    ...details,
    createdAt: FieldValue.serverTimestamp(),
  });
}

/**
 * HTTPS Endpoint: Desktop terminal requests a single-use, 5-minute pairing challenge.
 */
exports.createPairingChallenge = functions.https.onRequest(async (req, res) => {
  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'Method not allowed' });
  }
  const { deviceId, deviceName, platform } = req.body || {};
  if (!deviceId || typeof deviceId !== 'string' || deviceId.length < 8) {
    return res.status(400).json({ error: 'Invalid deviceId' });
  }

  const challengeId = crypto.randomBytes(16).toString('hex');
  const nonce = crypto.randomBytes(24).toString('base64url');
  const expiresAt = Date.now() + PAIRING_TTL_MS;

  await db.collection('pairing_challenges').doc(challengeId).set({
    deviceId,
    deviceName: String(deviceName || 'Desktop POS').slice(0, 80),
    platform: String(platform || 'desktop').slice(0, 32),
    nonceHash: hashNonce(nonce),
    status: 'pending',
    used: false,
    shopUid: null,
    branchId: null,
    expiresAt,
    createdAt: FieldValue.serverTimestamp(),
  });

  return res.status(200).json({ challengeId, nonce, expiresAt });
});

/**
 * Callable Function: Authenticated shop owner authorizes a pending QR pairing challenge.
 */
exports.authorizePairing = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Owner must be signed in.');
  }
  const { challengeId, nonce, branchId } = data || {};
  if (!challengeId || !nonce) {
    throw new functions.https.HttpsError('invalid-argument', 'Missing challengeId or nonce.');
  }

  const shopUid = context.auth.uid;
  const effectiveBranchId = typeof branchId === 'number' && branchId > 0 ? branchId : 1;
  const challengeRef = db.collection('pairing_challenges').doc(String(challengeId));

  await db.runTransaction(async (txn) => {
    const snap = await txn.get(challengeRef);
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', 'Pairing challenge not found.');
    }
    const ch = snap.data();
    if (ch.used || ch.status !== 'pending') {
      throw new functions.https.HttpsError('failed-precondition', 'Pairing challenge already used.');
    }
    if (Date.now() > ch.expiresAt) {
      throw new functions.https.HttpsError('deadline-exceeded', 'Pairing challenge expired.');
    }
    if (!verifyNonceHash(ch.nonceHash, nonce)) {
      throw new functions.https.HttpsError('permission-denied', 'Invalid pairing nonce.');
    }

    txn.update(challengeRef, {
      status: 'authorized',
      shopUid,
      branchId: effectiveBranchId,
      authorizedBy: context.auth.uid,
      authorizedAt: FieldValue.serverTimestamp(),
    });
  });

  await writeAuditLog(shopUid, 'PAIRING_AUTHORIZED', {
    challengeId,
    branchId: effectiveBranchId,
    authorizedBy: context.auth.uid,
  });

  return { success: true, shopUid, branchId: effectiveBranchId };
});

/**
 * HTTPS Endpoint: Desktop terminal claims a Firebase Custom Token after owner authorization.
 * Single-use: marks challenge as used atomically.
 */
exports.claimPairingToken = functions.https.onRequest(async (req, res) => {
  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'Method not allowed' });
  }
  const { challengeId, nonce, deviceId } = req.body || {};
  if (!challengeId || !nonce || !deviceId) {
    return res.status(400).json({ error: 'Missing challengeId, nonce, or deviceId' });
  }

  const challengeRef = db.collection('pairing_challenges').doc(String(challengeId));
  let claimed;

  try {
    claimed = await db.runTransaction(async (txn) => {
      const snap = await txn.get(challengeRef);
      if (!snap.exists) throw new Error('NOT_FOUND');
      const ch = snap.data();
      if (ch.used) throw new Error('ALREADY_USED');
      if (Date.now() > ch.expiresAt) throw new Error('EXPIRED');
      if (!verifyNonceHash(ch.nonceHash, nonce)) throw new Error('INVALID_NONCE');
      if (ch.deviceId !== deviceId) throw new Error('DEVICE_MISMATCH');
      if (ch.status !== 'authorized' || !ch.shopUid) throw new Error('NOT_AUTHORIZED');

      txn.update(challengeRef, {
        used: true,
        status: 'claimed',
        claimedAt: FieldValue.serverTimestamp(),
      });

      const terminalRef = db.collection('users').doc(ch.shopUid).collection('terminals').doc(deviceId);
      txn.set(terminalRef, {
        deviceId,
        deviceName: ch.deviceName,
        platform: ch.platform,
        branchId: ch.branchId || 1,
        active: true,
        authorizedBy: ch.authorizedBy,
        pairedAt: FieldValue.serverTimestamp(),
        lastSeenAt: FieldValue.serverTimestamp(),
      }, { merge: true });

      return ch;
    });
  } catch (err) {
    const code = err.message || 'ERROR';
    const status = code === 'NOT_AUTHORIZED' ? 409 : 403;
    return res.status(status).json({ error: code });
  }

  const terminalUid = `terminal_${claimed.shopUid}_${deviceId}`;
  const customToken = await admin.auth().createCustomToken(terminalUid, {
    shopUid: claimed.shopUid,
    deviceId,
    branchId: claimed.branchId || 1,
    role: 'terminal',
  });

  await writeAuditLog(claimed.shopUid, 'TERMINAL_PAIRED', {
    deviceId,
    branchId: claimed.branchId || 1,
  });

  return res.status(200).json({
    customToken,
    shopUid: claimed.shopUid,
    branchId: claimed.branchId || 1,
    deviceId,
  });
});

/**
 * Callable Function: Owner revokes a paired terminal and its refresh tokens.
 */
exports.revokeTerminal = functions.https.onCall(async (data, context) => {
  if (!context.auth) {
    throw new functions.https.HttpsError('unauthenticated', 'Owner must be signed in.');
  }
  const { deviceId } = data || {};
  if (!deviceId) {
    throw new functions.https.HttpsError('invalid-argument', 'Missing deviceId.');
  }

  const shopUid = context.auth.uid;
  const terminalRef = db.collection('users').doc(shopUid).collection('terminals').doc(String(deviceId));
  await terminalRef.set({
    active: false,
    revokedBy: context.auth.uid,
    revokedAt: FieldValue.serverTimestamp(),
  }, { merge: true });

  const terminalUid = `terminal_${shopUid}_${deviceId}`;
  try {
    await admin.auth().revokeRefreshTokens(terminalUid);
  } catch (_) {
    // Terminal UID may not have signed in yet
  }

  await writeAuditLog(shopUid, 'TERMINAL_REVOKED', {
    deviceId,
    revokedBy: context.auth.uid,
  });

  return { success: true };
});


// ==================== AUTHENTICATED SYNC GATEWAY (PHASE C.1) ====================

const SYNC_TABLE_ALLOWLIST = new Set([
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
]);

const SYNC_OP_ALLOWLIST = new Set(['INSERT', 'UPDATE', 'DELETE']);
const MAX_OPS_PER_BATCH = 50;

async function verifyTerminalRequest(req) {
  const authHeader = req.headers.authorization || '';
  if (!authHeader.startsWith('Bearer ')) {
    const err = new Error('MISSING_TOKEN');
    err.statusCode = 401;
    throw err;
  }
  const idToken = authHeader.slice(7).trim();
  let decoded;
  try {
    decoded = await admin.auth().verifyIdToken(idToken, true);
  } catch (e) {
    const err = new Error('INVALID_OR_REVOKED_TOKEN');
    err.statusCode = 401;
    throw err;
  }

  const { shopUid, deviceId, branchId, role } = decoded;
  if (!shopUid || !deviceId || role !== 'terminal') {
    const err = new Error('INVALID_TERMINAL_CLAIMS');
    err.statusCode = 403;
    throw err;
  }

  const termSnap = await db
    .collection('users')
    .doc(shopUid)
    .collection('terminals')
    .doc(deviceId)
    .get();
  if (!termSnap.exists || termSnap.data().active !== true) {
    const err = new Error('TERMINAL_REVOKED_OR_INACTIVE');
    err.statusCode = 403;
    throw err;
  }

  return {
    shopUid,
    deviceId,
    branchId: typeof branchId === 'number' ? branchId : 1,
  };
}

/**
 * HTTPS Endpoint: Idempotent, shop- and branch-scoped batch push.
 */
exports.syncPush = functions.https.onRequest(async (req, res) => {
  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'METHOD_NOT_ALLOWED' });
  }

  let auth;
  try {
    auth = await verifyTerminalRequest(req);
  } catch (e) {
    return res.status(e.statusCode || 401).json({ error: e.message });
  }

  const { operations } = req.body || {};
  if (!Array.isArray(operations) || operations.length === 0) {
    return res.status(400).json({ error: 'MISSING_OPERATIONS' });
  }
  if (operations.length > MAX_OPS_PER_BATCH) {
    return res.status(400).json({ error: 'BATCH_TOO_LARGE', max: MAX_OPS_PER_BATCH });
  }

  const results = [];
  for (const op of operations) {
    const { opId, table, recordId, operation, data } = op || {};
    if (!opId || !table || recordId == null || !operation) {
      results.push({ opId: opId || null, status: 'rejected', error: 'INVALID_OPERATION_SHAPE' });
      continue;
    }
    if (!SYNC_TABLE_ALLOWLIST.has(table) || !SYNC_OP_ALLOWLIST.has(operation)) {
      results.push({ opId, status: 'rejected', error: 'DISALLOWED_TABLE_OR_OP' });
      continue;
    }
    if (data && data.branch_id != null && Number(data.branch_id) !== auth.branchId) {
      results.push({ opId, status: 'rejected', error: 'CROSS_BRANCH_DENIED' });
      continue;
    }

    const opRef = db.collection('users').doc(auth.shopUid).collection('processed_ops').doc(String(opId));
    const docRef = db.collection('users').doc(auth.shopUid).collection(table).doc(String(recordId));

    try {
      const outcome = await db.runTransaction(async (txn) => {
        const opSnap = await txn.get(opRef);
        if (opSnap.exists) {
          return { opId, status: 'duplicate' };
        }

        if (operation === 'DELETE') {
          txn.set(
            docRef,
            {
              deleted: 1,
              branch_id: auth.branchId,
              updatedByDevice: auth.deviceId,
              server_updated_at: FieldValue.serverTimestamp(),
            },
            { merge: true }
          );
        } else {
          const payload = { ...(data || {}) };
          // Never allow clients to overwrite stock projection directly
          if (table === 'products' || table === 'product_batches') {
            delete payload.stock;
          }
          payload.branch_id = auth.branchId;
          payload.updatedByDevice = auth.deviceId;
          payload.server_updated_at = FieldValue.serverTimestamp();

          // Apply idempotent stock ledger delta for history events
          if (table === 'batch_stock_history' && payload.batch_id != null && payload.quantity_change != null) {
            const batchRef = db
              .collection('users')
              .doc(auth.shopUid)
              .collection('product_batches')
              .doc(String(payload.batch_id));
            const batchSnap = await txn.get(batchRef);
            const currentStock = batchSnap.exists ? Number(batchSnap.data().stock || 0) : 0;
            const nextStock = currentStock + Number(payload.quantity_change);
            txn.set(
              batchRef,
              {
                stock: nextStock,
                needs_reconciliation: nextStock < 0,
                server_updated_at: FieldValue.serverTimestamp(),
              },
              { merge: true }
            );
          }

          txn.set(docRef, payload, { merge: true });
        }

        txn.set(opRef, {
          opId: String(opId),
          table,
          recordId: String(recordId),
          operation,
          deviceId: auth.deviceId,
          branchId: auth.branchId,
          processedAt: FieldValue.serverTimestamp(),
        });

        return { opId, status: 'accepted' };
      });
      results.push(outcome);
    } catch (err) {
      results.push({ opId, status: 'rejected', error: 'TRANSACTION_FAILED' });
    }
  }

  return res.status(200).json({ results });
});

/**
 * HTTPS Endpoint: Incremental, cursor-paginated pull for a single allowlisted table.
 */
exports.syncPull = functions.https.onRequest(async (req, res) => {
  if (req.method !== 'GET' && req.method !== 'POST') {
    return res.status(405).json({ error: 'METHOD_NOT_ALLOWED' });
  }

  let auth;
  try {
    auth = await verifyTerminalRequest(req);
  } catch (e) {
    return res.status(e.statusCode || 401).json({ error: e.message });
  }

  const params = req.method === 'GET' ? req.query : (req.body || {});
  const table = String(params.table || '');
  if (!SYNC_TABLE_ALLOWLIST.has(table)) {
    return res.status(400).json({ error: 'DISALLOWED_TABLE' });
  }

  const sinceMs = Number(params.sinceMs || 0);
  const limit = Math.min(Math.max(Number(params.limit || 50), 1), 100);

  let q = db
    .collection('users')
    .doc(auth.shopUid)
    .collection(table)
    .where('server_updated_at', '>', Timestamp.fromMillis(sinceMs))
    .orderBy('server_updated_at', 'asc')
    .limit(limit);

  const snap = await q.get();
  const docs = [];
  let nextCursorMs = sinceMs;

  for (const d of snap.docs) {
    const data = d.data();
    if (data.branch_id != null && Number(data.branch_id) !== auth.branchId) {
      continue;
    }
    const ts = data.server_updated_at;
    const ms = ts && typeof ts.toMillis === 'function' ? ts.toMillis() : sinceMs;
    if (ms > nextCursorMs) nextCursorMs = ms;
    docs.push({ id: d.id, ...data, server_updated_at: ms });
  }

  return res.status(200).json({
    table,
    docs,
    nextCursorMs,
    hasMore: snap.docs.length === limit,
  });
});

// =========================================================================
// SMSAPI.lk Phone OTP Authentication & Legacy Account Linking
// Secrets required at deploy time (never hardcoded in app or repo):
//   SMS_API_TOKEN  - SMSAPI.lk Bearer token
//   SMS_SENDER_ID  - Approved sender ID (defaults to 'SMSAPI Demo')
// =========================================================================
const { createPhoneOtpHandlers } = require('./phone_otp');
const phoneOtpHandlers = createPhoneOtpHandlers({
  db,
  auth: admin.auth(),
  FieldValue,
  Timestamp,
});

exports.sendPhoneOtp = functions.https.onRequest(phoneOtpHandlers.sendPhoneOtp);
exports.verifyPhoneOtp = functions.https.onRequest(phoneOtpHandlers.verifyPhoneOtp);
exports.linkPhoneOtp = functions.https.onRequest(phoneOtpHandlers.linkPhoneOtp);
