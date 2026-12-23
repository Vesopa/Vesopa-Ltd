/**
 * Test cards of a venue's Hold Near Reader look, for the owner's own iPhone.
 *
 *     node tool/nfc-card-samples.js <slug> <out-folder> [source-folder]
 *
 * Signs with this server's own set-up (.env) and writes .pkpass files; a made
 * up member, no database, nothing issued or recorded, no web service (so the
 * cards never update), and each expires in 14 days. Three, because Apple does
 * not say when "Hold Near Reader" shows:
 *
 *   A  the look as set (QR and Hold Near Reader)
 *   B  the look without its QR
 *   C  the look without Face ID
 *   D  no Hold Near Reader: if D is added and A is refused, the certificate is
 *      an ordinary one, not Apple's "with NFC support"
 *
 * SAMPLE_CARDS=AD picks some; SAMPLE_NAME goes before the letter on the card, SAMPLE_MEMBER replaces both; SAMPLE_TYPE and SAMPLE_CER try another pass type
 * ID and its certificate (a file name in APPLE_WALLET_CERT_DIR).
 *
 * [source-folder] holds another copy of src/ and assets/ to build with, so a
 * look can be tried on a phone before it is deployed.
 */
const fs = require('fs');
const path = require('path');

const app = path.join(__dirname, '..');
const [slug, out, from = app] = process.argv.slice(2);
if (!slug || !out) { console.error('usage: node tool/nfc-card-samples.js <slug> <out-folder> [source-folder]'); process.exit(1); }
require(require.resolve('dotenv', { paths: [process.cwd(), app] })).config({ quiet: true });

const A = require(path.resolve(from, 'src', 'wallet_apple'));
const look = require(path.resolve(from, 'src', 'venue_looks')).lookFor(slug);
if (!look || !look.nfcCard) throw new Error(`${slug} has no nfcCard look`);

// The certificates' folder defaults to one beside src/, which a copy lacks.
const env = { ...process.env, APPLE_WALLET_WEB_SERVICE_URL: '' };
if (!env.APPLE_WALLET_CERT_DIR) env.APPLE_WALLET_CERT_DIR = path.join(process.cwd(), '..', 'passes_and_oauth');
if (process.env.SAMPLE_TYPE) env.APPLE_WALLET_NFC_TYPE = process.env.SAMPLE_TYPE;
if (process.env.SAMPLE_CER) env.APPLE_WALLET_NFC_CER = process.env.SAMPLE_CER;
const config = A.readConfig(env);
if (config.problems.length) throw new Error(config.problems.join('; '));
const cards = process.env.SAMPLE_CARDS || 'ABC';
// D has no tap, so it needs no NFC certificate from Apple.
if (cards !== 'D' && !A.nfcEdition(config, 'loyalty')) throw new Error("no Hold Near Reader cards here: the certificate is not Apple's NFC one, or the key or pass type is not set");

const expires = new Date(Date.now() + 14 * 86400000).toISOString().slice(0, 10);
fs.mkdirSync(out, { recursive: true });
for (const [letter, extra] of [['A', {}], ['B', { qr: false }], ['C', { faceId: false }], ['D', { tap: false }]]) {
  if (!cards.includes(letter)) continue;
  const built = A.buildPkpass({
    kind: 'loyalty', config, nfc: true, serial: `sample-${letter}-${Date.now()}.nfc`,
    assetsDir: path.resolve(from, 'assets', 'wallet'),
    brand: {
      office: 'sample', issuer_name: look.name, look_art: slug, look_phase: 'night',
      nfc_card: { ...look.nfcCard, ...extra }, latitude: look.location.lat, longitude: look.location.lon,
      support_phone: look.phone, homepage_url: look.website,
      terms: `Test card ${letter}. Not a real membership.`,
    },
    subject: {
      id: `sample-${letter}`, name: process.env.SAMPLE_MEMBER || `Test Card ${process.env.SAMPLE_NAME || ''}${letter}`, card_number: '000000000', member_no: '0', points: 105,
      tier: 'Gold', membership_until: '2027-09-30', expires_on: expires, scheme: 'Full member',
    },
  });
  const file = path.join(out, `${slug}-test-${letter}.pkpass`);
  fs.writeFileSync(file, built.bytes);
  console.log(`${file} ${Math.round(built.bytes.length / 1024)} KB ${built.passTypeIdentifier}`);
}
