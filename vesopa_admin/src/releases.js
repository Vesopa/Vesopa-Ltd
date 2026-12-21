/**
 * Our own Windows installers, beside the Microsoft Store (2026-10-05).
 *
 * "I think for a time being if we just store the exe on a drive or cloud that
 * I can access to download and install. If anyone has an issue I can
 * downgrade them or upgrade." (Nicki Tidbell)
 *
 * Built and signed on the owner's PC (tool/build-installers.ps1), copied to
 * this box and registered by scripts/add-release.js. Every version stays, so
 * a downgrade is installing an older one, by hand from Downloads or by the
 * app itself once its venue is set to that version under Versions.
 *
 * Two ways a file leaves here:
 *   /downloads/:id          a signed-in admin with releases.download
 *   /dl/:id/:sig/:file      a device told to update. The signature is an HMAC
 *                           of the release, so the address works without a
 *                           sign-in and cannot be guessed or walked.
 */
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const config = require('./config');
const db = require('./db');

/**
 * The apps, in the order Downloads lists them. `role` is the roles.js app.
 * `online` is its online installer (tool/build-online-installers.ps1), served
 * at /get/<online> and offered first on Downloads.
 */
const APPS = [
  { key: 'till', label: 'Vesopa EPOS (till)', short: 'Till', role: 'epos', online: 'VesopaEPOS-Online.exe' },
  { key: 'kitchen', label: 'Vesopa Kitchen', short: 'Kitchen', role: 'epos', online: 'VesopaKitchen-Online.exe' },
  { key: 'display', label: 'Vesopa Customer Display', short: 'Display', role: 'epos', online: 'VesopaDisplay-Online.exe' },
  { key: 'express', label: 'Vesopa Express (kiosk)', short: 'Express', role: 'epos', online: 'VesopaExpress-Online.exe' },
  { key: 'loyalty', label: 'Vesopa Loyalty', short: 'Loyalty', role: 'loyalty', online: 'VesopaLoyalty-Online.exe' },
  // Vesopa Go on phones and tablets (owner, 2026-12-21: "Publish the Android
  // and iOS app to the admin.vesopa.com"). Android: the signed APK each Go -
  // Android run builds (.github/workflows/go-android.yml). iPhone and iPad:
  // Apple allows no installing from a website, so each TestFlight build is a
  // row with the public TestFlight link (go-ios.yml).
  { key: 'go-android', label: 'Vesopa Go for Android (APK)', short: 'Go Android', role: 'epos', kind: 'apk' },
  { key: 'go-ios', label: 'Vesopa Go for iPhone and iPad', short: 'Go iPhone', role: 'epos', kind: 'link',
    link: 'https://testflight.apple.com/join/zgg5YSn8' },
];
/** The Windows apps: the ones a venue can be set to a version of (Versions) and the Store knows. */
const WINDOWS_APPS = APPS.filter((a) => !a.kind);
const BY_KEY = Object.fromEntries(APPS.map((a) => [a.key, a]));

function normalise(v) {
  const parts = String(v || '').trim().split('+')[0].split('.').map((p) => Number.parseInt(p, 10));
  if (!parts.length || parts.length > 4 || parts.some((p) => !Number.isFinite(p) || p < 0)) return null;
  while (parts.length > 3 && parts[parts.length - 1] === 0) parts.pop();
  return parts.join('.');
}

/** Newest first. */
function byVersion(a, b) {
  const x = a.version.split('.').map(Number);
  const y = b.version.split('.').map(Number);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const d = (y[i] || 0) - (x[i] || 0);
    if (d) return d;
  }
  return 0;
}

const safeFile = (name) => /^[A-Za-z0-9][A-Za-z0-9._-]{0,180}\.(exe|apk)$/.test(String(name || ''));

async function list({ app = null, withdrawn = false } = {}) {
  const where = [];
  const params = [];
  if (app) { where.push('app = ?'); params.push(app); }
  if (!withdrawn) where.push('withdrawn_at IS NULL');
  const rows = await db.all(`SELECT * FROM adm_releases ${where.length ? `WHERE ${where.join(' AND ')}` : ''}`, params);
  return rows.sort(byVersion);
}

async function get(id) {
  return db.one('SELECT * FROM adm_releases WHERE id = ?', [Number(id) || 0]);
}

async function find(app, version) {
  return db.one('SELECT * FROM adm_releases WHERE app = ? AND version = ? AND withdrawn_at IS NULL', [app, normalise(version)]);
}

function fileOf(release) {
  return path.join(config.RELEASES_DIR, release.app, release.file);
}

function sign(release) {
  if (!config.RELEASES_SECRET) return null;
  return crypto.createHmac('sha256', config.RELEASES_SECRET)
    .update(`${release.id}:${release.sha256}`).digest('hex').slice(0, 40);
}

/** The address a device is given. Null until RELEASES_SECRET is set. */
function deviceUrl(release) {
  const sig = sign(release);
  return sig ? `${config.BASE_URL}/dl/${release.id}/${sig}/${encodeURIComponent(release.file)}` : null;
}

function signatureOk(release, sig) {
  const want = sign(release);
  if (!want || typeof sig !== 'string' || sig.length !== want.length) return false;
  return crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(want));
}

function sha256Of(file) {
  return new Promise((resolve, reject) => {
    const h = crypto.createHash('sha256');
    fs.createReadStream(file).on('error', reject).on('data', (c) => h.update(c)).on('end', () => resolve(h.digest('hex')));
  });
}

/**
 * Put an uploaded installer in place and record it. Used by
 * scripts/add-release.js on the box; refuses to replace a version that is
 * already there, because a device may be part way through fetching it and its
 * hash is already in the back office.
 */
async function add({ app, version, source, signed = false, notes = null, by = null }) {
  if (!BY_KEY[app]) throw new Error(`No app called ${app}. One of: ${APPS.map((a) => a.key).join(', ')}.`);
  const v = normalise(version);
  if (!v) throw new Error(`${version} is not a version number.`);
  const file = path.basename(source);
  if (!safeFile(file)) throw new Error(`${file}: an installer is a .exe or .apk with a plain name.`);
  const want = BY_KEY[app].kind === 'apk' ? '.apk' : '.exe';
  if (BY_KEY[app].kind === 'link') throw new Error(`${BY_KEY[app].short} has no file: add it with --link.`);
  if (!file.endsWith(want)) throw new Error(`${BY_KEY[app].short} takes a ${want} file, not ${file}.`);
  const existing = await db.one('SELECT * FROM adm_releases WHERE app = ? AND version = ?', [app, v]);
  if (existing) throw new Error(`${BY_KEY[app].short} ${v} is already there (added ${existing.added_at}). Bump the version.`);
  const dir = path.join(config.RELEASES_DIR, app);
  fs.mkdirSync(dir, { recursive: true });
  const dest = path.join(dir, file);
  if (fs.existsSync(dest)) throw new Error(`${dest} already exists.`);
  fs.copyFileSync(source, dest);
  const size = fs.statSync(dest).size;
  const sha256 = await sha256Of(dest);
  const r = await db.run(
    'INSERT INTO adm_releases (app, version, file, size, sha256, signed, notes, added_by) VALUES (?,?,?,?,?,?,?,?)',
    [app, v, file, size, sha256, signed ? 1 : 0, notes ? String(notes).slice(0, 4000) : null, by]
  );
  return get(r.insertId);
}

/**
 * Mark a version as live on the Microsoft Store (2026-10-08), or record one
 * that is only on the Store. A venue set to it then moves its Store copies as
 * well as its installed ones: the back office sends a Store copy to the Store.
 */
async function addStore({ app, version, by = null }) {
  if (!BY_KEY[app]) throw new Error(`No app called ${app}. One of: ${APPS.map((a) => a.key).join(', ')}.`);
  const v = normalise(version);
  if (!v) throw new Error(`${version} is not a version number.`);
  const existing = await db.one('SELECT * FROM adm_releases WHERE app = ? AND version = ?', [app, v]);
  if (existing) {
    await db.run('UPDATE adm_releases SET store_live = 1 WHERE id = ?', [existing.id]);
    return get(existing.id);
  }
  const r = await db.run(
    "INSERT INTO adm_releases (app, version, file, size, sha256, signed, notes, added_by, store_live) VALUES (?,?,'',0,'',0,?,?,1)",
    [app, v, 'On the Microsoft Store only', by]
  );
  return get(r.insertId);
}

/**
 * A version that is installed from a link, not a file (Go on iPhone and iPad:
 * TestFlight). Listed on Downloads with the app's link.
 */
async function addLink({ app, version, notes = null, by = null }) {
  if (!BY_KEY[app] || BY_KEY[app].kind !== 'link') throw new Error(`${app} is not an app installed from a link.`);
  const v = normalise(version);
  if (!v) throw new Error(`${version} is not a version number.`);
  const existing = await db.one('SELECT * FROM adm_releases WHERE app = ? AND version = ?', [app, v]);
  if (existing) {
    if (notes) await db.run('UPDATE adm_releases SET notes = ? WHERE id = ?', [String(notes).slice(0, 4000), existing.id]);
    return get(existing.id);
  }
  const r = await db.run(
    "INSERT INTO adm_releases (app, version, file, size, sha256, signed, notes, added_by) VALUES (?,?,'',0,'',0,?,?)",
    [app, v, notes ? String(notes).slice(0, 4000) : null, by]
  );
  return get(r.insertId);
}

async function setStore(id, on) {
  await db.run('UPDATE adm_releases SET store_live = ? WHERE id = ?', [on ? 1 : 0, Number(id)]);
}

/** Whether there is an installer to hand out, rather than a Store-only row. */
const hasFile = (release) => !!(release && release.file);

/** How a version reaches a device, for the lists. */
const reach = (release) => (hasFile(release) ? (Number(release.store_live) ? 'EXE + Store' : 'EXE') : 'Store only');

async function withdraw(id, back = false) {
  await db.run(`UPDATE adm_releases SET withdrawn_at = ${back ? 'NULL' : 'UTC_TIMESTAMP()'} WHERE id = ?`, [Number(id)]);
}

const size = (bytes) => `${(Number(bytes || 0) / 1048576).toFixed(1)} MB`;

module.exports = { APPS, WINDOWS_APPS, BY_KEY, addLink, normalise, byVersion, list, get, find, fileOf, deviceUrl, signatureOk, sha256Of, add, addStore, setStore, hasFile, reach, withdraw, size, safeFile };
