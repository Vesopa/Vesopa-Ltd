/**
 * An application's logo: the tile people see (views/partials/app-mark.ejs and
 * app-pair.ejs), and scripts/app-logos.js, which gives each of Vesopa's own
 * its logo. No database: a list of rows stands in for the applications table.
 */

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ejs = require('ejs');

const root = path.join(__dirname, '..');
const ART = path.join(root, 'scripts', 'app-logos');
const UPLOADS = path.join(root, 'public', 'uploads', 'logos');

let apps = [];
const find = (key, value) => apps.find((a) => a[key] === value) || null;
const dbPath = path.join(root, 'src', 'db.js');
require.cache[dbPath] = { id: dbPath, filename: dbPath, loaded: true, exports: {
  one: async (sql, [value]) => { const a = find(/WHERE slug/.test(sql) ? 'slug' : 'id', value); return a && { ...a }; },
  query: async (sql, ours) => apps.filter((a) => !ours.includes(a.slug)).map((a) => ({ ...a })),
  execute: async (sql, values) => { find('id', values.at(-1)).logo_path = values.length > 1 ? values[0] : ''; },
  close: async () => {},
} };
const { run, slugs } = require('../scripts/app-logos');
const { sniff, MAX_BYTES } = require('../src/logos');

const partial = (name, data) => ejs.renderFile(path.join(root, 'views', 'partials', `${name}.ejs`), data);

test('every logo in scripts/app-logos can be stored: a square PNG of at most 512 px, under the limit', () => {
  assert.ok(slugs().length >= 19);
  for (const slug of slugs()) {
    const png = fs.readFileSync(path.join(ART, `${slug}.png`));
    assert.equal(sniff(png), 'image/png', slug);
    const [w, h] = [png.readUInt32BE(16), png.readUInt32BE(20)];
    assert.ok(w === h && w >= 256 && w <= 512, `${slug}: ${w} x ${h}`);
    assert.ok(png.length <= MAX_BYTES, slug);
  }
});

test('each of ours gets its logo once; one that was set stays; one copied from another application is not its own', async (t) => {
  const made = new Set();
  const file = (clientId, bytes = 'x') => {
    fs.mkdirSync(UPLOADS, { recursive: true });
    const name = `${clientId}-000000000000.png`;
    fs.writeFileSync(path.join(UPLOADS, name), bytes); made.add(name);
    return `/uploads/logos/${name}`;
  };
  t.after(() => { for (const f of fs.readdirSync(UPLOADS)) if (made.has(f) || f.startsWith('testlogo')) fs.unlinkSync(path.join(UPLOADS, f)); });
  const art = (slug) => fs.readFileSync(path.join(ART, `${slug}.png`));
  const stored = (slug) => fs.readFileSync(path.join(root, 'public', find('slug', slug).logo_path));

  const till = file('testlogotill', 'the till, as somebody set it');
  apps = [
    { id: 1, slug: 'vesopa-epos', client_id: 'testlogotill', logo_path: till },
    { id: 2, slug: 'vesopa-go', client_id: 'testlogogo', logo_path: till }, // made as a copy of the till's row
    { id: 3, slug: 'vesopa-kitchen', client_id: 'testlogokitchen', logo_path: '' },
    { id: 4, slug: 'vesopa-gift', client_id: 'testlogogift', logo_path: '/uploads/logos/testlogogift-lost.png' }, // its file is gone
    { id: 5, slug: 'a-customers-own-app', client_id: 'testlogotheirs', logo_path: '' },
  ];
  const lines = [];
  await run([], (s) => lines.push(s));

  assert.ok(lines.includes('vesopa-epos: has one'));
  for (const slug of ['vesopa-go', 'vesopa-kitchen', 'vesopa-gift']) {
    assert.ok(lines.includes(`${slug}: set`), slug);
    assert.deepEqual(stored(slug), art(slug), slug);
  }
  assert.ok(lines.includes('vesopa-menu: not here'));
  assert.equal(String(stored('vesopa-epos')), 'the till, as somebody set it', 'and its file was not deleted with the copy');
  assert.equal(find('id', 5).logo_path, '');
  assert.equal(lines.at(-1), 'other applications, left alone: 1 (1 with no logo)');
  assert.ok(!lines.join().includes('customer'), 'the log is public: not ours, not named');

  const again = [];
  const before = apps.map((a) => a.logo_path);
  await run([], (s) => again.push(s));
  assert.ok(!again.some((s) => s.endsWith(': set')), 'a second run changes nothing');
  assert.deepEqual(apps.map((a) => a.logo_path), before);

  await run(['--replace', 'vesopa-epos'], () => {});
  assert.deepEqual(stored('vesopa-epos'), art('vesopa-epos'), 'replaced when named');
  await assert.rejects(run(['--replace', 'a-customers-own-app']), /usage/);
  await assert.rejects(run(['vesopa-epos']), /usage/);
});

test('the tile: the logo, or the first letter of the name', async () => {
  assert.match(await partial('app-mark', { app: { name: 'Vesopa Go', logo_path: '/uploads/logos/x.png' } }), /<img class="app-logo" src="\/uploads\/logos\/x\.png" alt=""/);
  const letter = async (name) => (await partial('app-mark', { app: { name, logo_path: '' } })).match(/app-logo-letter" aria-hidden="true">(.*)<\/span>/)[1];
  assert.equal(await letter('harbour Bookings'), 'H');
  assert.equal(await letter(' “Ŵyl” Cymru'), 'Ŵ');
  assert.equal(await letter('<b>'), 'B');
  assert.equal(await letter(null), '?');
});

test("beside Vesopa's icon, except our own products, whose logo has the V already", async () => {
  const icons = async (application) => ((await partial('app-pair', { application })).match(/class="app-logo/g) || []).length;
  const joined = ['vesopa-alexa', 'vesopa-metric', 'scrumv-express']; // ours, with no V in their logo
  for (const slug of slugs()) {
    assert.equal(await icons({ slug, name: slug, logo_path: '/a.png' }), joined.includes(slug) ? 2 : 1, slug);
  }
  assert.equal(await icons({ slug: 'claude', name: 'Claude', logo_path: '/a.png' }), 2);
  assert.equal(await icons({ slug: 'vesopa-rewards', name: 'Vesopa Rewards', logo_path: '/a.png' }), 2, 'a developer may call theirs Vesopa: it is never shown as ours');
  assert.equal(await icons({ slug: 'bookings', name: 'Bookings', logo_path: '' }), 2);
  assert.match(await partial('app-pair', { application: { slug: 'vesopa-alexa', name: 'Alexa', logo_path: '/a.png' } }), /go-icon\.png/);
});
