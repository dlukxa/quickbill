const crypto = require('crypto');

const SMS_API_URL = 'https://v2.smsapi.lk/api/v1/sms/single';
const OTP_TTL_MS = 5 * 60 * 1000; // 5 minutes
const RESEND_COOLDOWN_MS = 60 * 1000; // 60 seconds
const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
const MAX_OTP_PER_HOUR = 5;
const MAX_OTP_PER_DAY = 10;
const MAX_IP_OTP_PER_HOUR = 15;
const MAX_VERIFY_ATTEMPTS = 5;

/**
 * Normalizes Sri Lankan mobile numbers into canonical formats.
 * Accepts: `07XXXXXXXX`, `7XXXXXXXX`, `947XXXXXXXX`, `+947XXXXXXXX` (with spaces/dashes).
 * Returns `null` if invalid.
 */
function normalizeSriLankanPhone(raw) {
  if (typeof raw !== 'string') return null;
  const digits = raw.replace(/[\s\-()]/g, '').replace(/^\+/, '');
  let subscriber = null;
  if (/^07\d{8}$/.test(digits)) {
    subscriber = digits.slice(1); // 7XXXXXXXX
  } else if (/^7\d{8}$/.test(digits)) {
    subscriber = digits;
  } else if (/^947\d{8}$/.test(digits)) {
    subscriber = digits.slice(2);
  }
  if (!subscriber) return null;
  return {
    subscriber,
    local: `0${subscriber}`,
    gateway: `94${subscriber}`,
    e164: `+94${subscriber}`,
  };
}

function hashOtp(gateway, otp, pepper) {
  const secret = pepper || 'qb-otp-default-pepper-change-in-prod';
  return crypto
    .createHash('sha256')
    .update(`${secret}|${gateway}|${String(otp).trim()}`)
    .digest('hex');
}

function hashesEqual(hexA, hexB) {
  if (typeof hexA !== 'string' || typeof hexB !== 'string') return false;
  const a = Buffer.from(hexA, 'hex');
  const b = Buffer.from(hexB, 'hex');
  if (a.length === 0 || a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

function maskEmail(email) {
  if (typeof email !== 'string' || !email.includes('@')) return 'your email';
  const [name, domain] = email.split('@');
  const visible = name.length <= 2 ? name.slice(0, 1) : name.slice(0, 3);
  return `${visible}***@${domain}`;
}

function setCors(res) {
  res.set('Access-Control-Allow-Origin', '*');
  res.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
  res.set('Access-Control-Allow-Headers', 'Content-Type, Authorization');
}

function getClientIpHash(req) {
  const fwd = req.headers?.['x-forwarded-for'];
  const ip = typeof fwd === 'string' && fwd.length > 0
    ? fwd.split(',')[0].trim()
    : (req.ip || req.socket?.remoteAddress || 'unknown');
  return crypto.createHash('sha256').update(`qb-ip|${ip}`).digest('hex').slice(0, 24);
}

async function sendSmsViaSmsApi({ recipient, content, token, senderId, fetchImpl = fetch }) {
  if (!token || !token.trim()) {
    const err = new Error('SMS service is not configured (missing SMS_API_TOKEN secret).');
    err.statusCode = 503;
    throw err;
  }

  const res = await fetchImpl(SMS_API_URL, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token.trim()}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      sender_id: (senderId && senderId.trim()) ? senderId.trim() : 'SMSAPI Demo',
      recipient,
      content,
    }),
  });

  if (!res.ok) {
    const bodyText = await res.text().catch(() => '');
    const err = new Error(`SMS gateway error (${res.status}). ${bodyText}`.trim());
    err.statusCode = 502;
    throw err;
  }

  return res.json().catch(() => ({ ok: true }));
}

function createPhoneOtpHandlers({
  db,
  auth,
  FieldValue,
  Timestamp,
  getConfig = () => ({
    token: process.env.SMS_API_TOKEN || '',
    senderId: process.env.SMS_SENDER_ID || 'SMSAPI Demo',
    pepper: process.env.OTP_HASH_PEPPER || process.env.SMS_API_TOKEN || '',
  }),
  fetchImpl = fetch,
}) {
  async function consumeOtpRecord(phone, otp, purpose, pepper) {
    const ref = db.collection('phone_otps').doc(phone.gateway);
    const nowMs = Date.now();
    const expectedHash = hashOtp(phone.gateway, otp, pepper);

    return db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists) {
        return { ok: false, status: 400, code: 'otp-not-found', message: 'OTP not found. Please request a new code.' };
      }
      const data = snap.data() || {};
      if (data.used === true) {
        return { ok: false, status: 400, code: 'otp-used', message: 'This OTP code was already used. Request a new code.' };
      }
      if (purpose && data.purpose && data.purpose !== purpose) {
        return { ok: false, status: 400, code: 'otp-purpose-mismatch', message: 'Invalid OTP purpose. Please request a new code.' };
      }
      const expiresAtMs = data.expiresAt?.toMillis ? data.expiresAt.toMillis() : Number(data.expiresAtMs || 0);
      if (!expiresAtMs || nowMs > expiresAtMs) {
        tx.update(ref, { used: true, expiredAt: FieldValue.serverTimestamp() });
        return { ok: false, status: 400, code: 'otp-expired', message: 'OTP expired. Please request a new code.' };
      }
      const attempts = Number(data.attempts || 0);
      if (attempts >= MAX_VERIFY_ATTEMPTS) {
        tx.update(ref, { used: true });
        return { ok: false, status: 429, code: 'too-many-attempts', message: 'Too many invalid attempts. Please request a new OTP.' };
      }
      if (!hashesEqual(data.otpHash, expectedHash)) {
        const nextAttempts = attempts + 1;
        tx.update(ref, {
          attempts: nextAttempts,
          ...(nextAttempts >= MAX_VERIFY_ATTEMPTS ? { used: true } : {}),
        });
        return {
          ok: false,
          status: 400,
          code: 'invalid-otp',
          message: `Invalid OTP code. ${Math.max(0, MAX_VERIFY_ATTEMPTS - nextAttempts)} attempt(s) left.`,
        };
      }

      tx.update(ref, {
        used: true,
        verifiedAt: FieldValue.serverTimestamp(),
      });
      return { ok: true };
    });
  }

  /**
   * HTTP POST /sendPhoneOtp
   * Body: { phone: "0771234567", purpose?: "login" | "link" }
   */
  async function sendPhoneOtp(req, res) {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    try {
      const phone = normalizeSriLankanPhone(req.body?.phone);
      if (!phone) {
        return res.status(400).json({
          code: 'invalid-phone',
          message: 'Please enter a valid Sri Lankan mobile number (e.g. 077 123 4567).',
        });
      }

      const purpose = req.body?.purpose === 'link' ? 'link' : 'login';
      const { token, senderId, pepper } = getConfig();
      const nowMs = Date.now();
      const ipHash = getClientIpHash(req);
      const otp = String(crypto.randomInt(100000, 1000000));
      const otpHash = hashOtp(phone.gateway, otp, pepper);

      const otpRef = db.collection('phone_otps').doc(phone.gateway);
      const ipRef = db.collection('phone_otp_rate_limits').doc(ipHash);

      const rateCheck = await db.runTransaction(async (tx) => {
        const [otpSnap, ipSnap] = await Promise.all([tx.get(otpRef), tx.get(ipRef)]);
        const otpData = otpSnap.exists ? (otpSnap.data() || {}) : {};
        const ipData = ipSnap.exists ? (ipSnap.data() || {}) : {};

        const lastSentMs = Number(otpData.lastSentMs || 0);
        if (lastSentMs && nowMs - lastSentMs < RESEND_COOLDOWN_MS) {
          const waitSec = Math.ceil((RESEND_COOLDOWN_MS - (nowMs - lastSentMs)) / 1000);
          return {
            ok: false,
            status: 429,
            code: 'cooldown',
            retryAfterSec: waitSec,
            message: `Please wait ${waitSec}s before requesting another OTP.`,
          };
        }

        const recentPhoneSends = Array.isArray(otpData.sendTimestamps)
          ? otpData.sendTimestamps.filter((ts) => nowMs - Number(ts) < DAY_MS)
          : [];
        const hourlyPhoneSends = recentPhoneSends.filter((ts) => nowMs - Number(ts) < HOUR_MS);
        if (hourlyPhoneSends.length >= MAX_OTP_PER_HOUR) {
          return {
            ok: false,
            status: 429,
            code: 'hourly-limit',
            message: 'Too many OTP requests for this number. Please try again in an hour.',
          };
        }
        if (recentPhoneSends.length >= MAX_OTP_PER_DAY) {
          return {
            ok: false,
            status: 429,
            code: 'daily-limit',
            message: 'Daily OTP limit reached for this number. Please try again tomorrow.',
          };
        }

        const recentIpSends = Array.isArray(ipData.sendTimestamps)
          ? ipData.sendTimestamps.filter((ts) => nowMs - Number(ts) < HOUR_MS)
          : [];
        if (recentIpSends.length >= MAX_IP_OTP_PER_HOUR) {
          return {
            ok: false,
            status: 429,
            code: 'ip-limit',
            message: 'Too many OTP requests from this network. Please try again later.',
          };
        }

        tx.set(otpRef, {
          phoneE164: phone.e164,
          phoneLocal: phone.local,
          purpose,
          otpHash,
          attempts: 0,
          used: false,
          lastSentMs: nowMs,
          sendTimestamps: [...recentPhoneSends, nowMs],
          expiresAt: Timestamp.fromMillis(nowMs + OTP_TTL_MS),
          updatedAt: FieldValue.serverTimestamp(),
        });

        tx.set(ipRef, {
          sendTimestamps: [...recentIpSends, nowMs],
          updatedAt: FieldValue.serverTimestamp(),
        });

        return { ok: true };
      });

      if (!rateCheck.ok) {
        return res.status(rateCheck.status).json(rateCheck);
      }

      const content = purpose === 'link'
        ? `QuickBill POS phone link code: ${otp}. Valid for 5 minutes. Do not share.`
        : `QuickBill POS login code: ${otp}. Valid for 5 minutes. Do not share.`;

      try {
        await sendSmsViaSmsApi({
          recipient: phone.gateway,
          content,
          token,
          senderId,
          fetchImpl,
        });
      } catch (smsErr) {
        // Invalidate the unsent OTP and clear cooldown so the user can retry cleanly once fixed
        await otpRef.set({ used: true, lastSentMs: 0, sendError: true }, { merge: true }).catch(() => {});
        const status = smsErr.statusCode || 502;
        return res.status(status).json({
          code: status === 503 ? 'sms-not-configured' : 'sms-failed',
          message: smsErr.message || 'Failed to send SMS OTP.',
        });
      }

      return res.status(200).json({
        ok: true,
        phone: phone.e164,
        cooldownSec: Math.round(RESEND_COOLDOWN_MS / 1000),
        expiresInSec: Math.round(OTP_TTL_MS / 1000),
      });
    } catch (err) {
      console.error('sendPhoneOtp error:', err);
      return res.status(500).json({ code: 'internal', message: 'Could not send OTP right now.' });
    }
  }

  /**
   * HTTP POST /verifyPhoneOtp
   * Body: { phone: "0771234567", otp: "123456" }
   * Returns Firebase Custom Token (`customToken`) for sign-in via REST or SDK.
   */
  async function verifyPhoneOtp(req, res) {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    try {
      const phone = normalizeSriLankanPhone(req.body?.phone);
      const otp = String(req.body?.otp || '').trim();
      if (!phone || !/^\d{6}$/.test(otp)) {
        return res.status(400).json({
          code: 'invalid-input',
          message: 'Enter a valid mobile number and 6-digit OTP code.',
        });
      }

      const { pepper } = getConfig();
      const check = await consumeOtpRecord(phone, otp, 'login', pepper);
      if (!check.ok) {
        return res.status(check.status).json(check);
      }

      // 1. Check if a Firebase Auth user already owns this verified phone number
      let userRecord = null;
      try {
        userRecord = await auth.getUserByPhoneNumber(phone.e164);
      } catch (e) {
        if (e.code !== 'auth/user-not-found') throw e;
      }

      let isNewUser = false;

      if (!userRecord) {
        // 2. Smart Duplicate Guard: avoid creating an empty duplicate shop if a
        // legacy Email/Google owner already saved this phone number in Firestore.
        const existingShopSnap = await db
          .collection('users')
          .where('phone', 'in', [phone.local, phone.gateway, phone.e164])
          .limit(1)
          .get();

        if (!existingShopSnap.empty) {
          const shopData = existingShopSnap.docs[0].data() || {};
          const masked = maskEmail(shopData.email);
          return res.status(409).json({
            code: 'existing-email-account',
            maskedEmail: masked,
            message:
              `මේ දුරකථන අංකය දැනටමත් Google/Email ගිණුමකට (${masked}) සම්බන්ධ කර ඇත. ` +
              `කරුණාකර Google/Email එකෙන් log වී Settings → Link Phone හරහා සම්බන්ධ කරන්න.`,
          });
        }

        // 3. Truly brand-new shop — create Firebase Auth user + root user profile
        userRecord = await auth.createUser({
          phoneNumber: phone.e164,
        });
        isNewUser = true;

        await db.collection('users').doc(userRecord.uid).set(
          {
            uid: userRecord.uid,
            phone: phone.local,
            phone_e164: phone.e164,
            auth_method: 'phone_otp',
            created_at: FieldValue.serverTimestamp(),
            updated_at: FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
      }

      const customToken = await auth.createCustomToken(userRecord.uid, {
        authMode: 'owner',
        phoneVerified: true,
      });

      return res.status(200).json({
        ok: true,
        uid: userRecord.uid,
        phone: phone.e164,
        email: userRecord.email || null,
        isNewUser,
        customToken,
      });
    } catch (err) {
      console.error('verifyPhoneOtp error:', err);
      return res.status(500).json({ code: 'internal', message: 'OTP verification failed.' });
    }
  }

  /**
   * HTTP POST /linkPhoneOtp
   * Header: `Authorization: Bearer <owner Firebase ID token>`
   * Body: { phone: "0771234567", otp: "123456" }
   * Links a verified SL phone number to the caller's existing Email/Google UID (0 data loss).
   */
  async function linkPhoneOtp(req, res) {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    try {
      const authHeader = req.headers?.authorization || '';
      if (!authHeader.startsWith('Bearer ')) {
        return res.status(401).json({ code: 'unauthenticated', message: 'Please sign in first.' });
      }
      const idToken = authHeader.slice('Bearer '.length).trim();
      let decoded;
      try {
        decoded = await auth.verifyIdToken(idToken);
      } catch (_) {
        return res.status(401).json({ code: 'invalid-token', message: 'Session expired. Please sign in again.' });
      }

      // Disallow terminal tokens from mutating owner identity
      if (decoded.deviceId && decoded.shopUid) {
        return res.status(403).json({ code: 'forbidden', message: 'Only the shop owner can link a phone number.' });
      }

      const phone = normalizeSriLankanPhone(req.body?.phone);
      const otp = String(req.body?.otp || '').trim();
      if (!phone || !/^\d{6}$/.test(otp)) {
        return res.status(400).json({
          code: 'invalid-input',
          message: 'Enter a valid mobile number and 6-digit OTP code.',
        });
      }

      const { pepper } = getConfig();
      const check = await consumeOtpRecord(phone, otp, 'link', pepper);
      if (!check.ok) {
        return res.status(check.status).json(check);
      }

      // Ensure no other Firebase account already uses this phone number
      try {
        const existingOwner = await auth.getUserByPhoneNumber(phone.e164);
        if (existingOwner && existingOwner.uid !== decoded.uid) {
          return res.status(409).json({
            code: 'phone-already-linked',
            message: 'This phone number is already linked to another QuickBill account.',
          });
        }
      } catch (e) {
        if (e.code !== 'auth/user-not-found') throw e;
      }

      await auth.updateUser(decoded.uid, { phoneNumber: phone.e164 });
      await db.collection('users').doc(decoded.uid).set(
        {
          phone: phone.local,
          phone_e164: phone.e164,
          updated_at: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      return res.status(200).json({
        ok: true,
        uid: decoded.uid,
        phone: phone.e164,
      });
    } catch (err) {
      console.error('linkPhoneOtp error:', err);
      return res.status(500).json({ code: 'internal', message: 'Could not link phone number.' });
    }
  }

  return { sendPhoneOtp, verifyPhoneOtp, linkPhoneOtp };
}

module.exports = {
  normalizeSriLankanPhone,
  hashOtp,
  hashesEqual,
  maskEmail,
  sendSmsViaSmsApi,
  createPhoneOtpHandlers,
};
