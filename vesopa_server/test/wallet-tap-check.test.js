'use strict';

// tool/wallet-tap-check.js: what it calls right and wrong, and that it prints no number.

const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { google, apple } = require('../tool/wallet-tap-check');

const pair = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const other = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const pem = (k) => k.publicKey.export({ format: 'pem', type: 'spki' });
const tap = { enabled: true, keyVersion: 2, collectorId: 55414480, publicKey: pair.publicKey.export({ format: 'der', type: 'spki' }).toString('base64') };
const look = { poster: { loyalty: 'club.members' } };
const member = { suffix: 'm1', number: '105000123' };

async function run({ key = pair, version = '2', klass = { enableSmartTap: true, redemptionIssuers: ['338800'] }, cards } = {}) {
  const said = [];
  const pages = cards || [[{ state: 'ACTIVE', hasUsers: true, smartTapRedemptionValue: '105000123' }], [{ state: 'ACTIVE', hasUsers: false }]];
  const get = async (at) => {
    if (at === '/issuer/338800') return { status: 200, body: { smartTapMerchantData: { smartTapMerchantId: '55414480', authenticationKeys: [{ id: 1, publicKeyPem: pem(other) }, { id: Number(version), publicKeyPem: pem(key) }] } } };
    if (at.startsWith('/genericClass/')) return { status: 200, body: klass };
    if (at.startsWith('/genericObject?')) { const n = Number((/token=(\d+)/.exec(at) || [])[1] || 0); return { status: 200, body: { resources: pages[n], pagination: pages[n + 1] ? { nextPageToken: String(n + 1) } : {} } }; }
    if (at.startsWith('/genericObject/')) return { status: 200, body: { state: 'ACTIVE', hasUsers: true, smartTapRedemptionValue: '105000123' } };
    return { status: 404, body: {} };
  };
  await google({ get, issuerId: '338800', tap, look, member, say: (ok, words) => said.push([ok, words]) });
  assert.ok(!JSON.stringify(said).includes('105000123'), 'no card number');
  return said;
}
const wrong = (said) => said.filter(([ok]) => ok === false).map(([, w]) => w).join('\n');

test('Google: all of it right, over more than one page of cards', async () => {
  const said = await run();
  assert.equal(wrong(said), '');
  assert.ok(said.some(([, w]) => /2 made, 2 active, 1 on phones, 1 with a number/.test(w)));
});

test('Google: another key, an old version, tap off, not our issuer, a card with nothing to send', async () => {
  assert.match(wrong(await run({ key: other })), /other half/);
  assert.match(wrong(await run({ version: '3' })), /key version 2 \(it has: 1, 3\)/);
  assert.match(wrong(await run({ klass: { redemptionIssuers: ['338800'] } })), /Hold near reader is on/);
  assert.match(wrong(await run({ klass: { enableSmartTap: true, redemptionIssuers: ['1'] } })), /our readers may read it/);
  assert.match(wrong(await run({ cards: [[{ state: 'ACTIVE', hasUsers: true }]] })), /on phones without one: 1/);
});

test('Apple: the ordinary certificate is what stops it', () => {
  const x = Buffer.from(pair.publicKey.export({ format: 'jwk' }).x, 'base64url');
  const nfcKey = Buffer.concat([Buffer.alloc(27, 1), x]).toString('base64');
  const reader = { enabled: true, types: [{ id: 'pass.com.example' }], keys: [{ id: crypto.createHash('sha256').update(x).digest().subarray(0, 4) }] };
  const said = [];
  apple({ config: { nfcKey, nfcType: 'pass.com.example' }, reader, enhanced: false, say: (ok, w) => said.push([ok, w]) });
  assert.deepEqual(said.map(([ok]) => ok), [true, true, true, false]);
  assert.match(said[3][1], /no reader can read it/);
});
