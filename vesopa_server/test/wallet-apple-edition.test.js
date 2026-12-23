/**
 * Which card an iPhone is handed: the Hold Near Reader one, or the standard
 * card when the phone was given that one before and never added it.
 */
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { editionToOffer } = require('../src/wallet_apple_service');

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'vesopa-edition-'));
fs.writeFileSync(path.join(dir, 'm.cer'), Buffer.from('060a2a864886f7636406011a', 'hex'));
const config = { nfcKey: 'k', nfcType: 'pass.com.vesopa.memberships', nfcKinds: ['loyalty'], certDir: dir, nfcCer: 'm.cer', webServiceUrl: 'https://x' };
const claims = { office: 'club@example.com', kind: 'loyalty', sub: 7 };
const db = ({ pass = { apple_serial: 'S1' }, seen = {}, fail = false } = {}) => ({
  asked: [],
  async query(sql, params) {
    if (fail) throw new Error('down');
    this.asked.push(params);
    return [[sql.includes('epos_wallet_events') ? seen : pass]];
  },
});
const offer = (pool, more = {}) => editionToOffer({ pool, config: { ...config, ...(more.config || {}) }, claims: { ...claims, ...(more.claims || {}) }, asked: more.asked });

(async () => {
  assert.strictEqual(await offer(db({ pass: undefined })), true, 'a new member gets the tap card');
  assert.strictEqual(await offer(db({ seen: { added: null, fetched: null } })), true, 'never fetched');
  const again = db({ seen: { added: '0', fetched: '1' } });
  assert.strictEqual(await offer(again), false, 'fetched, never added: the standard card');
  assert.deepStrictEqual(again.asked[1], ['pass.com.vesopa.memberships', 10, 'club@example.com', 'S1.nfc']);
  assert.strictEqual(await offer(db({ seen: { added: '1', fetched: '3' } })), true, 'added before, so it works on their phone');
  assert.strictEqual(await offer(db(), { asked: 'standard' }), false);
  assert.strictEqual(await offer(db({ seen: { added: '0', fetched: '1' } }), { asked: 'tap' }), true);
  assert.strictEqual(await offer(db({ seen: { added: '0', fetched: '1' } }), { config: { webServiceUrl: '' } }), true, 'no registrations to judge by');
  assert.strictEqual(await offer(db({ fail: true })), true, 'a database problem changes nothing');
  assert.strictEqual(await offer(db(), { claims: { kind: 'giftcard' } }), false, 'gift cards have no tap edition');
  assert.strictEqual(await offer(db(), { config: { nfcType: '' } }), false, 'switched off');
  fs.rmSync(dir, { recursive: true, force: true });
  console.log('wallet-apple-edition: 10 checks passed');
})().catch((e) => { console.error(e); process.exit(1); });
