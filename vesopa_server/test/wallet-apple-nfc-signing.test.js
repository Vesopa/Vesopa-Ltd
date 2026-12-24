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
fs.writeFileSync(at('nfc.ext'), '1.2.840.113635.100.6.1.26=ASN1:NULL\n');
for (const [file, type] of [
  ['loyalty_pass', 'pass.com.vesopa.loyalty'],
  ['membership_pass', 'pass.com.vesopa.membership'],
  ['memberships_pass', 'pass.com.vesopa.memberships'],
]) {
  ssl(['req', '-new', '-key', at('pass.key'), '-out', at(`${file}.csr`), '-subj', `/UID=${type}/CN=Pass Type ID: ${type}`]);
  ssl(['x509', '-req', '-in', at(`${file}.csr`), '-CA', at('wwdr.pem'), '-CAkey', at('ca.key'),
    '-CAcreateserial', '-days', '2', '-out', at(`${file}.pem`),
    // Apple's mark of an NFC ("enhanced") pass certificate, on that one only.
    ...(file === 'memberships_pass' ? ['-extfile', at('nfc.ext')] : [])]);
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

check('an ordinary pass certificate never makes a tap card', () => {
  assert.strictEqual(A.enhancedCertificate(at('memberships_pass.cer')), true);
  assert.strictEqual(A.enhancedCertificate(at('loyalty_pass.cer')), false);
  assert.strictEqual(A.enhancedCertificate(at('none.cer')), false);
  assert.strictEqual(A.nfcEdition(A.readConfig({ ...env, APPLE_WALLET_NFC_CER: 'loyalty_pass.cer' }), 'loyalty'), false);
  // Every certificate held on 2026-12-22 is the ordinary kind.
  const held = path.join(__dirname, '..', '..', 'passes_and_oauth');
  for (const f of fs.readdirSync(held).filter((n) => n.endsWith('.cer'))) {
    const der = fs.readFileSync(path.join(held, f));
    assert.ok(der.includes(Buffer.from('060a2a864886f76364060110', 'hex')), `${f} is a pass certificate`);
  }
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

check("the reader's key: always compressed, the same key, and only P-256", () => {
  const crypto = require('crypto');
  const read = (b64) => crypto.createPublicKey({ key: Buffer.from(b64, 'base64'), format: 'der', type: 'spki' }).export({ format: 'jwk' });
  const signs = new Set();
  for (let i = 0; i < 24; i++) {
    const { publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
    const long = publicKey.export({ format: 'der', type: 'spki' }).toString('base64');
    const short = A.compactReaderKey(long);
    assert.strictEqual(Buffer.from(short, 'base64').length, 59);
    assert.deepStrictEqual(read(short), read(long));
    assert.strictEqual(A.compactReaderKey(short), short);
    assert.strictEqual(A.compactReaderKey(publicKey.export({ format: 'pem', type: 'spki' })), short);
    signs.add(Buffer.from(short, 'base64')[26]);
  }
  assert.deepStrictEqual([...signs].sort(), [2, 3]);
  // As openssl writes it, byte for byte.
  fs.writeFileSync(at('reader.pem'), `-----BEGIN PUBLIC KEY-----\n${env.APPLE_WALLET_NFC_KEY.match(/.{1,64}/g).join('\n')}\n-----END PUBLIC KEY-----\n`);
  const ref = ssl(['ec', '-pubin', '-in', at('reader.pem'), '-pubout', '-conv_form', 'compressed', '-outform', 'DER']);
  assert.strictEqual(A.compactReaderKey(env.APPLE_WALLET_NFC_KEY), Buffer.from(ref).toString('base64'));
  const warn = console.warn;
  console.warn = () => {};
  try {
    const p384 = crypto.generateKeyPairSync('ec', { namedCurve: 'secp384r1' }).publicKey.export({ format: 'der', type: 'spki' }).toString('base64');
    for (const bad of ['', 'MFkw', p384]) assert.strictEqual(A.compactReaderKey(bad), '');
  } finally { console.warn = warn; }
});

check('the NFC edition: storeCard, memberships type, the reader key, signed by memberships', () => {
  const files = unzip(nfc.bytes);
  const json = JSON.parse(files['pass.json']);
  assert.strictEqual(nfc.passTypeIdentifier, 'pass.com.vesopa.memberships');
  assert.strictEqual(json.passTypeIdentifier, 'pass.com.vesopa.memberships');
  assert.strictEqual(json.serialNumber, 'S1.nfc');
  assert.ok(json.storeCard);
  assert.strictEqual(json.nfc.message, '999800002');
  // Apple Wallet refuses the uncompressed form ("isn't a valid EC compact public key").
  assert.match(json.nfc.encryptionPublicKey, /^MDkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDIgA[CD]/);
  const who = signer(files);
  assert.match(who, /pass\.com\.vesopa\.memberships/);
  assert.doesNotMatch(who, /pass\.com\.vesopa\.loyalty/);
});

check("a venue's own Hold Near Reader look: poster, QR, its art, its message; the held card unchanged", () => {
  const look = require('../src/venue_looks').lookFor('pontardawe-rfc');
  const club = {
    ...brand, look_art: 'pontardawe-rfc', nfc_card: look.nfcCard, latitude: look.location.lat, longitude: look.location.lon, google: look.google,
  };
  const link = { url: 'https://example.com/me', type: 'membershipBenefits', label: 'More' };
  const member = { ...subject, tier: 'Gold', membership_until: '2027-09-30' };
  const build = (extra, on = true) => unzip(A.buildPkpass({
    kind: 'loyalty', config, brand: { ...club, nfc_card: { ...look.nfcCard, ...extra } }, subject: member, assetsDir, serial: 'S2', nfc: on, link,
  }).bytes);
  const files = build({});
  const json = JSON.parse(files['pass.json']);
  assert.ok(json.posterGeneric && json.storeCard && json.nfc);
  assert.strictEqual(json.barcodes[0].message, '999800002');
  assert.strictEqual(json.backgroundColor, 'rgb(36, 6, 9)');
  assert.strictEqual(json.featuredActions, undefined);
  assert.strictEqual(json.logoText, undefined);
  assert.strictEqual(json.nfc.requiresAuthentication, true);
  assert.strictEqual(json.sharingProhibited, true);
  assert.strictEqual(json.locations.length, 1);
  assert.strictEqual(json.locations[0].relevantText, look.nfcCard.nearby);
  assert.deepStrictEqual(json.storeCard.primaryFields, [], 'no words over the picture');
  assert.strictEqual(json.storeCard.secondaryFields[0].value, 'Alex');
  assert.strictEqual(json.storeCard.secondaryFields[0].label, 'MEMBER \u00b7 GOLD');
  assert.deepStrictEqual(json.posterGeneric.primaryFields.map((f) => f.key), ['member', 'tier', 'until']);
  const art = (n) => fs.readFileSync(path.join(assetsDir, 'looks', 'pontardawe-rfc', 'lounge', n));
  for (const n of ['artwork@3x.png', 'primaryLogo@2x.png', 'strip@2x.png', 'logo@2x.png', 'icon@3x.png']) assert.ok(files[n].equals(art(n)), n);
  assert.match(signer(files), /pass\.com\.vesopa\.memberships/);

  const open = JSON.parse(build({ qr: false, faceId: false })['pass.json']);
  assert.strictEqual(open.barcodes, undefined);
  assert.strictEqual(open.nfc.requiresAuthentication, false);
  assert.strictEqual(open.sharingProhibited, undefined);

  const held = build({}, false);
  const old = JSON.parse(held['pass.json']);
  assert.strictEqual(old.nfc, undefined);
  assert.strictEqual(old.backgroundColor, 'rgb(17, 17, 17)');
  assert.ok(old.featuredActions && old.logoText);
  assert.ok(!held['strip@2x.png'].equals(art('strip@2x.png')));
});

check('the push connection for the NFC edition uses the memberships certificate', () => {
  const { cert } = A.pemForKind('loyalty', config, true);
  fs.writeFileSync(at('push.pem'), cert);
  assert.match(String(ssl(['x509', '-in', at('push.pem'), '-noout', '-subject'])), /pass\.com\.vesopa\.memberships/);
});

fs.rmSync(dir, { recursive: true, force: true });
console.log(`\n${passed} checks passed\n`);
