/**
 * The NFC edition of a member's card, signed for real with throwaway material.
 *
 * Owner, 2026-12-18: "hold near reader work complete with testing properly".
 * Apple approved NFC as a new pass type, pass.com.vesopa.memberships, with its
 * own certificate issued for the same key as the other five. This makes that
 * arrangement here from nothing (a pretend Apple CA, one key, a certificate
 * per pass type, the .p12) and checks that:
 *
 *   - the card members already hold is still signed with its own certificate
 *     and carries no `nfc`;
 *   - the NFC edition is a storeCard under pass.com.vesopa.memberships, with
 *     serial + ".nfc" and the reader's key, and is signed with the
 *     memberships certificate (a pass signed by a certificate for another type
 *     is refused by the iPhone without a word);
 *   - both signatures verify against the CA, as Wallet checks them.
 *
 * Needs the `openssl` command, as the server does.
 */
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const zlib = require('zlib');
const { execFileSync } = require('child_process');

const A = require('../src/wallet_apple');

let passed = 0;
function check(name, fn) {
  try {
    fn();
    passed++;
    console.log(`  ok  ${name}`);
  } catch (e) {
    console.log(`  FAIL  ${name}\n        ${e.message}`);
    process.exitCode = 1;
  }
}

console.log('\nApple Wallet NFC edition, signed\n');

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'vesopa-nfc-sign-'));
const at = (n) => path.join(dir, n);
const ssl = (args) => execFileSync('openssl', args, { stdio: 'pipe', cwd: dir });

// A pretend WWDR: a CA, then one key with a certificate per pass type.
ssl(['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', at('ca.key'), '-out', at('wwdr.pem'),
  '-days', '2', '-subj', '/CN=Test WWDR']);
ssl(['genrsa', '-out', at('pass.key'), '2048']);
for (const [file, type] of [
  ['loyalty_pass', 'pass.com.vesopa.loyalty'],
  ['membership_pass', 'pass.com.vesopa.membership'],
  ['memberships_pass', 'pass.com.vesopa.memberships'],
]) {
  ssl(['req', '-new', '-key', at('pass.key'), '-out', at(`${file}.csr`), '-subj', `/UID=${type}/CN=Pass Type ID: ${type}`]);
  ssl(['x509', '-req', '-in', at(`${file}.csr`), '-CA', at('wwdr.pem'), '-CAkey', at('ca.key'),
    '-CAcreateserial', '-days', '2', '-out', at(`${file}.pem`)]);
  ssl(['x509', '-in', at(`${file}.pem`), '-outform', 'DER', '-out', at(`${file}.cer`)]);
}
ssl(['pkcs12', '-export', '-inkey', at('pass.key'), '-in', at('loyalty_pass.pem'), '-out', at('vesopa_wallet.p12'),
  '-passout', 'pass:test']);

const env = {
  APPLE_WALLET_DIR: dir,
  APPLE_WALLET_CERT_DIR: dir,
  APPLE_WWDR_CERT: at('wwdr.pem'),
  APPLE_WALLET_P12_PASSWORD: 'test',
  APPLE_WALLET_NFC_KEY: 'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEYlOpshCZJPcMMXj6nItseGEK7YfuR6bGd+yLibo/qNu72gCAQudvXhweQVtY6Fb0RYWv9uKC0PvmLvUGpfGfow==',
  APPLE_WALLET_NFC_TYPE: 'pass.com.vesopa.memberships',
};
const config = A.readConfig(env);

check('the server reads the set-up as complete', () => {
  assert.deepStrictEqual(config.problems, []);
  assert.strictEqual(A.nfcEdition(config, 'loyalty'), true);
});

/** The files of a .pkpass, from its central directory. */
function unzip(bytes) {
  const files = {};
  const end = bytes.length - 22;
  let p = bytes.readUInt32LE(end + 16);
  for (let i = 0, n = bytes.readUInt16LE(end + 10); i < n; i++) {
    const nameLength = bytes.readUInt16LE(p + 28);
    const local = bytes.readUInt32LE(p + 42);
    const name = bytes.subarray(p + 46, p + 46 + nameLength).toString('utf8');
    const from = local + 30 + bytes.readUInt16LE(local + 26) + bytes.readUInt16LE(local + 28);
    files[name] = zlib.inflateRawSync(bytes.subarray(from, from + bytes.readUInt32LE(p + 20)));
    p += 46 + nameLength + bytes.readUInt16LE(p + 30) + bytes.readUInt16LE(p + 32);
  }
  return files;
}

/** Who signed it, after checking the signature against the CA and manifest. */
function signer(files) {
  fs.writeFileSync(at('sig.der'), files.signature);
  fs.writeFileSync(at('manifest.json'), files['manifest.json']);
  ssl(['smime', '-verify', '-binary', '-inform', 'DER', '-in', at('sig.der'), '-content', at('manifest.json'),
    '-CAfile', at('wwdr.pem'), '-purpose', 'any', '-out', at('out.json')]);
  return String(ssl(['pkcs7', '-inform', 'DER', '-in', at('sig.der'), '-print_certs', '-noout']));
}

const brand = { issuer_name: 'Pontardawe RFC', look_phase: 'night', hex_background: '#111111' };
const subject = { id: 'cust-1', name: 'Alex', card_number: '999800002', points: 105 };
const assetsDir = path.join(__dirname, '..', 'assets', 'wallet');

let plain;
let nfc;
check('both editions build and sign', () => {
  plain = A.buildPkpass({ kind: 'loyalty', config, brand, subject, assetsDir, serial: 'S1' });
  nfc = A.buildPkpass({ kind: 'loyalty', config, brand, subject, assetsDir, serial: 'S1.nfc', nfc: true });
});

check('the card members hold: its own type and certificate, no nfc', () => {
  const files = unzip(plain.bytes);
  const json = JSON.parse(files['pass.json']);
  assert.strictEqual(json.passTypeIdentifier, 'pass.com.vesopa.loyalty');
  assert.strictEqual(json.nfc, undefined);
  assert.match(signer(files), /pass\.com\.vesopa\.loyalty/);
});

check('the NFC edition: storeCard, memberships type, the reader key, signed by memberships', () => {
  const files = unzip(nfc.bytes);
  const json = JSON.parse(files['pass.json']);
  assert.strictEqual(nfc.passTypeIdentifier, 'pass.com.vesopa.memberships');
  assert.strictEqual(json.passTypeIdentifier, 'pass.com.vesopa.memberships');
  assert.strictEqual(json.serialNumber, 'S1.nfc');
  assert.ok(json.storeCard);
  assert.strictEqual(json.nfc.message, '999800002');
  assert.strictEqual(json.nfc.encryptionPublicKey, env.APPLE_WALLET_NFC_KEY);
  const who = signer(files);
  assert.match(who, /pass\.com\.vesopa\.memberships/);
  assert.doesNotMatch(who, /pass\.com\.vesopa\.loyalty/);
});

check('the push connection for the NFC edition uses the memberships certificate', () => {
  const { cert } = A.pemForKind('loyalty', config, true);
  fs.writeFileSync(at('push.pem'), cert);
  assert.match(String(ssl(['x509', '-in', at('push.pem'), '-noout', '-subject'])), /pass\.com\.vesopa\.memberships/);
});

fs.rmSync(dir, { recursive: true, force: true });
console.log(`\n${passed} checks passed\n`);
