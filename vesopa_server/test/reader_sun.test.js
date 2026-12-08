'use strict';

// NTAG 424 DNA SUN taps (src/reader_sun.js): the CMAC, the counter, and the
// venue's keys as a setting (without them, the tag's plain id as before).

const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');

const { cmac, verify, sunStore } = require('../src/reader_sun');
const creds = require('../src/reader_credentials');

const ZERO = Buffer.alloc(16);

/** A SUN URL as a tag with these keys would give for (uid, ctr). */
function sunUrl(uidHex, ctr, metaKey, fileKey) {
  const uid = Buffer.from(uidHex, 'hex');
  const ctrBytes = Buffer.from([ctr & 0xff, (ctr >> 8) & 0xff, (ctr >> 16) & 0xff]);
  const plain = Buffer.concat([Buffer.from([0xc7]), uid, ctrBytes, crypto.randomBytes(5)]);
  const c = crypto.createCipheriv('aes-128-cbc', metaKey, ZERO);
  c.setAutoPadding(false);
  const picc = Buffer.concat([c.update(plain), c.final()]);
  const session = cmac(fileKey, Buffer.concat([Buffer.from([0x3c, 0xc3, 0x00, 0x01, 0x00, 0x80]), uid, ctrBytes]));
  const full = cmac(session, Buffer.alloc(0));
  const mac = Buffer.from([1, 3, 5, 7, 9, 11, 13, 15].map((i) => full[i]));
  return `https://go.vesopaepos.com/t?picc_data=${picc.toString('hex').toUpperCase()}&cmac=${mac.toString('hex').toUpperCase()}`;
}

test('AES-CMAC is RFC 4493; NXP\'s published SUN example checks out', () => {
  const k = Buffer.from('2b7e151628aed2a6abf7158809cf4f3c', 'hex');
  assert.equal(cmac(k, Buffer.alloc(0)).toString('hex'), 'bb1d6929e95937287fa37d129b756746');
  assert.equal(cmac(k, Buffer.from('6bc1bee22e409f96e93d7e117393172a', 'hex')).toString('hex'), '070a16b46b4d4144f79bdd9dd04a287c');
  assert.equal(cmac(k, Buffer.from('6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411', 'hex')).toString('hex'), 'dfa66747de9ae63030ca32611497c827');
  const url = 'https://sdm.nfcdeveloper.com/tag?picc_data=EF963FF7828658A599F3041510671E88&cmac=94EED9EE65337086';
  assert.deepEqual(verify(url, ZERO, ZERO), { uid: '04DE5F1EACC040', ctr: 61 });
  assert.equal(verify(url.replace('94EED9EE65337086', '94EED9EE65337087'), ZERO, ZERO).error, 'bad_cmac');
  assert.equal(verify(url, Buffer.alloc(16, 1), ZERO).error, 'bad_key');
  assert.equal(verify('https://x/?nothing=1', ZERO, ZERO).error, 'not_sun');
});

test('the venue\'s keys are a setting: plain id without them, checked and counted with them', async () => {
  const meta = crypto.randomBytes(16);
  const file = crypto.randomBytes(16);
  const sun = sunStore(null, 'test-secret');
  const store = creds.credentialStore(null);
  const uid = '04A1B2C3D4E5F6';
  const tap = (ctr, extra = {}) => creds.credentialOf({ type: 'sun', value: sunUrl(uid, ctr, meta, file), uid, ...extra });

  // No keys: the plain id, as a uid tap (a card enrolled by its id before still works).
  let c = sun.check('kitchen@x', tap(1));
  assert.deepEqual(c.cred, { type: 'uid', value: uid, tech: 'ntag424' });
  assert.equal(sun.check('kitchen@x', creds.credentialOf({ type: 'sun', value: sunUrl(uid, 1, meta, file) })).reason, 'sun_not_set_up');
  assert.equal(store.resolve('kitchen@x', tap(1)).reason, 'sun_unchecked', 'never named unchecked');

  assert.equal((await sun.setKeys('kitchen@x', 'zz', file.toString('hex'))).status, 400);
  await sun.setKeys('kitchen@x', meta.toString('hex'), file.toString('hex'), 'boss@x');
  assert.deepEqual(Object.keys(sun.status('kitchen@x')).sort(), ['factory', 'set', 'set_at']);
  assert.equal(sun.status('other@x').set, false);

  c = sun.check('kitchen@x', tap(5));
  assert.equal(c.cred.identity, uid);
  assert.equal(c.cred.verified, true);
  // Linked by a checked tap: a later tap with a higher counter names them...
  const member = '11111111-2222-3333-4444-555555555555';
  assert.equal((await store.link('kitchen@x', c.cred, { holderKind: 'member', holderId: member })).ok, true);
  assert.equal(store.resolve('kitchen@x', sun.check('kitchen@x', tap(6)).cred).outcome, 'ok');
  // ...the same or a lower counter is a copy...
  assert.equal(sun.check('kitchen@x', tap(6)).reason, 'replayed');
  assert.equal(sun.check('kitchen@x', tap(2)).reason, 'replayed');
  // ...and the tag's plain id alone (which a cloned tag can show) is refused.
  const plain = store.resolve('kitchen@x', creds.credentialOf({ type: 'uid', value: uid }));
  assert.deepEqual([plain.outcome, plain.reason], ['refused', 'needs_sun']);
  // Wrong keys, or a plain id that is not the one inside: refused.
  assert.equal(sun.check('kitchen@x', creds.credentialOf({ type: 'sun', value: sunUrl(uid, 9, crypto.randomBytes(16), file) })).reason, 'sun_invalid');
  assert.equal(sun.check('kitchen@x', tap(10, { uid: '04000000000000' })).reason, 'sun_invalid');
  // Unchecked, it cannot be linked.
  assert.equal((await store.link('kitchen@x', tap(11), { holderKind: 'member', holderId: member })).status, 400);

  await sun.clearKeys('kitchen@x');
  assert.equal(sun.status('kitchen@x').set, false);
});

test('keys are sealed with the server secret', async () => {
  const saved = [];
  const pool = { query: async (sql, args) => { if (/INSERT INTO bo_reader_sun_keys/.test(sql)) saved.push(args); return [[]]; } };
  const sun = sunStore(pool, 'test-secret');
  await sun.ready;
  const meta = 'a1'.repeat(16);
  await sun.setKeys('kitchen@x', meta, 'b2'.repeat(16), 'boss@x');
  assert.equal(saved.length, 1);
  assert.ok(!saved[0][1].includes(meta), 'not kept in the clear');
});
