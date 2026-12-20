// The Smart Tap reader key for Vesopa Go (src/go_smart_tap.js): every form
// the secret may arrive in, the wrong curve refused, the public half derived.
const assert = require('assert');
const crypto = require('crypto');
const { readConfig, pkcs8Of, DEFAULT_COLLECTOR_ID } = require('../src/go_smart_tap');

const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const sec1 = privateKey.export({ format: 'pem', type: 'sec1' });
const pkcs8 = privateKey.export({ format: 'der', type: 'pkcs8' }).toString('base64');
const spki = publicKey.export({ format: 'der', type: 'spki' }).toString('base64');

assert.strictEqual(pkcs8Of(sec1), pkcs8, 'EC PRIVATE KEY PEM');
assert.strictEqual(pkcs8Of(sec1.replace(/\n/g, '\\n')), pkcs8, 'PEM with \\n escaped (a one-line .env value)');
assert.strictEqual(pkcs8Of(Buffer.from(sec1).toString('base64')), pkcs8, 'base64 of the PEM');
assert.strictEqual(pkcs8Of(pkcs8), pkcs8, 'base64 PKCS#8 DER');
assert.strictEqual(pkcs8Of(''), null);
assert.strictEqual(pkcs8Of('not a key'), null);
const p384 = crypto.generateKeyPairSync('ec', { namedCurve: 'secp384r1' }).privateKey.export({ format: 'pem', type: 'sec1' });
assert.strictEqual(pkcs8Of(p384), null, 'only P-256');

const on = readConfig({ GOOGLE_SMART_TAP_KEY: sec1 });
assert.deepStrictEqual(
  { enabled: on.enabled, keyVersion: on.keyVersion, collectorId: on.collectorId, publicKey: on.publicKey },
  { enabled: true, keyVersion: 1, collectorId: DEFAULT_COLLECTOR_ID, publicKey: spki });
assert.strictEqual(readConfig({ GOOGLE_SMART_TAP_KEY: sec1, GOOGLE_SMART_TAP_KEY_VERSION: '2', GOOGLE_SMART_TAP_COLLECTOR_ID: '123' }).collectorId, 123);
assert.deepStrictEqual(readConfig({}), { enabled: false });
console.log('go-smart-tap: ok');
