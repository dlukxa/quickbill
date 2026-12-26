const { test } = require('node:test');
const assert = require('node:assert/strict');
const {
  normalizeSriLankanPhone,
  hashOtp,
  hashesEqual,
  maskEmail,
  sendSmsViaSmsApi,
} = require('../phone_otp');

test('normalizeSriLankanPhone accepts all valid SL formats', () => {
  for (const input of ['0771234567', '077 123 4567', '771234567', '94771234567', '+94 77-123-4567']) {
    const out = normalizeSriLankanPhone(input);
    assert.deepEqual(out, {
      subscriber: '771234567',
      local: '0771234567',
      gateway: '94771234567',
      e164: '+94771234567',
    });
  }
});

test('normalizeSriLankanPhone rejects invalid numbers', () => {
  for (const bad of ['', '0112345678', '07712345', '077123456789', '+15551234567', 'abc']) {
    assert.equal(normalizeSriLankanPhone(bad), null, `Expected null for ${bad}`);
  }
});

test('hashOtp + hashesEqual verify deterministically without plaintext storage', () => {
  const h1 = hashOtp('94771234567', '482910', 'test-pepper');
  const h2 = hashOtp('94771234567', '482910', 'test-pepper');
  const hWrong = hashOtp('94771234567', '482911', 'test-pepper');
  assert.equal(h1.length, 64);
  assert.equal(hashesEqual(h1, h2), true);
  assert.equal(hashesEqual(h1, hWrong), false);
});

test('maskEmail hides email prefix safely', () => {
  assert.equal(maskEmail('nuwanudesh50@gmail.com'), 'nuw***@gmail.com');
  assert.equal(maskEmail('ab@shop.lk'), 'a***@shop.lk');
  assert.equal(maskEmail(''), 'your email');
});

test('sendSmsViaSmsApi posts exact SMSAPI.lk payload with Bearer auth', async () => {
  let capturedUrl = null;
  let capturedOpts = null;
  const mockFetch = async (url, opts) => {
    capturedUrl = url;
    capturedOpts = opts;
    return { ok: true, json: async () => ({ status: 'sent' }) };
  };

  await sendSmsViaSmsApi({
    recipient: '94771234567',
    content: 'QuickBill POS login code: 123456.',
    token: 'secret-token-123',
    senderId: 'QuickBill',
    fetchImpl: mockFetch,
  });

  assert.equal(capturedUrl, 'https://v2.smsapi.lk/api/v1/sms/single');
  assert.equal(capturedOpts.method, 'POST');
  assert.equal(capturedOpts.headers.Authorization, 'Bearer secret-token-123');
  assert.deepEqual(JSON.parse(capturedOpts.body), {
    sender_id: 'QuickBill',
    recipient: '94771234567',
    content: 'QuickBill POS login code: 123456.',
  });
});

test('sendSmsViaSmsApi rejects cleanly when SMS_API_TOKEN is missing', async () => {
  await assert.rejects(
    () =>
      sendSmsViaSmsApi({
        recipient: '94771234567',
        content: 'Test',
        token: '',
      }),
    (err) => err.statusCode === 503
  );
});
