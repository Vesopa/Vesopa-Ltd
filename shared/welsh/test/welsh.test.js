'use strict';
// node --test shared/welsh/test/welsh.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { createWelsh, walkHtml, norm } = require('../welsh');

const ROOT = path.join(__dirname, '..', '..', '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'welsh-'));
const file = (name, o) => { const f = path.join(tmp, name); fs.writeFileSync(f, JSON.stringify(o)); return f; };
const site = (words, live = {}, more = {}) => createWelsh({
  dict: file('d.json', words), live: file('l.json', live),
  isPublic: (p) => ['/', '/pricing'].includes(p), isNever: (p) => /^\/(admin|api)(\/|$)|\.[a-z0-9]+$/.test(p),
  origin: () => 'https://x.test', places: [[/<nav>/, (link, [all]) => all + link()]], ...more,
});

test('a sentence is swapped whole, with its markup in Welsh order', () => {
  const w = site({ 'Take a <1>break</1> from {1} <2/>forms.': '<2/>Cymerwch <1>hoe</1> o {1} ffurflen.' });
  assert.equal(w.translate('<p class="a">\n  Take a <em>break</em> from 12 <i class="ic"></i>forms.\n</p>'),
    '<p class="a">\n  <i class="ic"></i>Cymerwch <em>hoe</em> o 12 ffurflen.\n</p>');
});

test('a page with no Welsh for it comes out byte for byte as it went in', () => {
  const w = site({});
  for (const html of ['<p>One &amp; two &lt;b&gt; <a href="#x">three</a> it’s</p>', '<ul><li>A<li>B</ul><p>broken <b>tag</p>', '<!-- <p>x</p> --><script>if (a<b && c>d) "<p>x</p>"</script>', '<p title="a > b">x</p><textarea><b>Hi</b></textarea>']) assert.equal(w.translate(html), html);
});

test('what a visitor typed cannot become markup', () => {
  const w = site({ 'Hello and welcome {1}': 'Helo a chroeso {1}' });
  assert.equal(w.translate('<p>Hello and welcome &lt;img src=x onerror=alert(1)&gt;</p>'), '<p>Helo a chroeso &lt;img src=x onerror=alert(1)&gt;</p>');
  assert.equal(w.translate('<p>Hello and welcome &amp;lt;b&amp;gt;</p>'), '<p>Helo a chroeso &amp;lt;b&amp;gt;</p>');
  assert.equal(w.translate('<input placeholder="Hello and welcome &quot; onfocus=&quot;x">'), '<input placeholder="Helo a chroeso &quot; onfocus=&quot;x">');
});

test('English plurals, dates and lists on one line', () => {
  const w = site({ '{1} item{2}': '{1} eitem', 'due {1}': 'erbyn {1}', Paid: 'Wedi talu', 'Status: {1}': 'Statws: {1}' });
  assert.equal(w.translate('<b>3 items</b><b>1 item</b>'), '<b>3 eitem</b><b>1 eitem</b>');
  assert.equal(w.translate('<b>due 03 May 2026 · 3 items</b>'), '<b>erbyn 03 Mai 2026 · 3 eitem</b>');
  assert.equal(w.translate('<b>Status: Paid</b>'), '<b>Statws: Wedi talu</b>');
  assert.equal(w.translate('<b>You may 3 times</b>'), '<b>You may 3 times</b>');
});

test('a short pattern does not catch a sentence that happens to fit it', () => {
  const w = site({ '{1} item{2}': '{1} eitem', 'Order {1}': 'Archeb {1}', '{1} for {2}': '{1} am {2}' });
  for (const s of ['Your list, then the items', 'Order here, skip the queue', 'Published for you']) assert.equal(w.translate(`<p>${s}</p>`), `<p>${s}</p>`);
  assert.equal(w.translate('<p>Order VH-12</p><p>12 items</p>'), '<p>Archeb VH-12</p><p>12 eitem</p>');
});

test('a text box: its hint is in Welsh, what is typed in it is not touched', () => {
  const w = site({ 'Your message': 'Eich neges', Paid: 'Wedi talu' });
  assert.equal(w.translate('<textarea name="m" placeholder="Your message">Paid</textarea>'), '<textarea name="m" placeholder="Eich neges">Paid</textarea>');
});

test('links go to the Welsh page when there is one; files and private pages keep their address', () => {
  const w = site({});
  assert.equal(w.translate('<a href="/pricing?a=1#b">.</a><a href="/">.</a><a href="/account">.</a><a href="//evil.test">.</a><a href="#q">.</a><img src="assets/a.png">'),
    '<a href="/cy/pricing?a=1#b">.</a><a href="/cy/">.</a><a href="/account">.</a><a href="//evil.test">.</a><a href="#q">.</a><img src="/assets/a.png">');
});

test('each language names the other, for search engines and visitors', () => {
  const w = site({});
  const page = '<html><head><link rel="canonical" href="https://x.test/pricing"></head><body><nav></nav></body></html>';
  const cy = w.decorate(page, { lang: 'cy', path: '/pricing', base: 'https://x.test' });
  assert.match(cy, /canonical" href="https:\/\/x\.test\/cy\/pricing"/);
  assert.match(cy, /hreflang="en-GB" href="https:\/\/x\.test\/pricing"/);
  assert.match(cy, /hreflang="cy" href="https:\/\/x\.test\/cy\/pricing"/);
  assert.match(cy, /href="\/pricing\?lang=en"[^>]*>.*English/);
  assert.match(w.decorate(page, { lang: 'en', path: '/pricing', base: 'https://x.test' }), /href="\/cy\/pricing"[^>]*>.*Cymraeg/);
  assert.doesNotMatch(w.decorate(page, { lang: 'cy', path: '/account', base: 'https://x.test' }), /rel="alternate"/);
});

/** One request through the middleware, without a server. */
function ask(w, url, { cookie = '', method = 'GET', body = '<html><head></head><body><nav></nav>Hi</body></html>' } = {}) {
  const out = { cookies: [] };
  const req = { url, method, headers: { cookie }, get path() { return this.url.split('?')[0]; } };
  const res = {
    locals: {}, h: {}, append: (_, v) => out.cookies.push(v), set(k, v) { this.h[k] = v; }, get(k) { return this.h[k]; }, vary() {}, type() { return this; },
    redirect: (a, b) => { out.to = typeof a === 'number' ? b : a; }, send: (b) => { out.body = b; return res; },
  };
  w.middleware(req, res, () => { out.next = req.url; out.lang = req.lang; if (method === 'POST') res.redirect('/pricing'); else res.send(body); });
  return out;
}

test('addresses: /cy/ is remembered, English is one press away, nothing leads off the site', () => {
  const w = site({ Hi: 'Helo' });
  assert.match(ask(w, '/cy/pricing').body, /Helo/);
  assert.equal(ask(w, '/cy/pricing?x=1').next, '/pricing?x=1');
  assert.match(ask(w, '/cy/').cookies[0], /vesopa_lang=cy/);
  assert.equal(ask(w, '/pricing?x=1', { cookie: 'vesopa_lang=cy' }).to, '/cy/pricing?x=1');
  const en = ask(w, '/pricing?lang=en&x=1', { cookie: 'vesopa_lang=cy' });
  assert.equal(en.to, '/pricing?x=1'); assert.match(en.cookies[0], /vesopa_lang=en/);
  assert.match(ask(w, '/account', { cookie: 'vesopa_lang=cy' }).body, /Helo/);
  assert.equal(ask(w, '/cy/account').to, '/account');
  assert.match(ask(w, '/pricing').body, /Hi/);
  assert.equal(ask(w, '/admin', { cookie: 'vesopa_lang=cy' }).lang, undefined);
  assert.equal(ask(w, '/try', { cookie: 'vesopa_lang=cy', method: 'POST' }).to, '/cy/pricing');
  assert.equal(ask(w, '/cy/a.png').next, '/a.png');
  for (const start of ['', '/cy']) for (const slip of ['//evil.test/x', '/\\evil.test/x', '//\\/evil.test/x', '///evil.test', '//evil.test/admin']) {
    for (const q of ['', '?lang=en', '?lang=cy', '?lang=en&x=//evil.test']) for (const cookie of ['', 'vesopa_lang=cy']) {
      const a = ask(w, start + slip + q, { cookie });
      assert.doesNotMatch(a.to || '/', /^(\/[/\\]|[^/])/, start + slip + q);
      assert.doesNotMatch(a.body || '', /href="(\/[/\\]|https?:\/\/evil)/, start + slip + q);
    }
  }
});

test('an application can ask for Welsh; the sign-in address keeps every parameter', () => {
  const w = site({ Hi: 'Helo' });
  const a = ask(w, '/oauth/authorize?client_id=x&state=a%2Bb&ui_locales=cy');
  assert.equal(a.next, '/oauth/authorize?client_id=x&state=a%2Bb&ui_locales=cy');
  assert.match(a.body, /Helo/); assert.match(a.cookies[0], /vesopa_lang=cy/);
  assert.match(ask(w, '/oauth/authorize?ui_locales=cy', { cookie: 'vesopa_lang=en' }).body, /Hi/);
  const sw = new URL(ask(w, '/oauth/authorize?state=a%2Bb&redirect_uri=https%3A%2F%2Fapp.test%2Fcb%3Fx%3D1&lang=cy').to, 'https://x.test');
  assert.equal(sw.searchParams.get('state'), 'a+b'); assert.equal(sw.searchParams.get('redirect_uri'), 'https://app.test/cb?x=1');
});

test('a page with a security policy: the added style carries its nonce, and a form answer has no switch', () => {
  const w = site({}, {}, { nonce: () => 'abc' });
  const html = ask(w, '/pricing').body;
  assert.match(html, /<style nonce="abc">/); assert.match(html, /data-lang-switch/);
});

test('nothing a person can type or send makes a page slow', () => {
  const w = site({ 'Deliver to {1}{2}, {3}{4}, {5} {6}': 'Danfon i {1}{2}, {3}{4}, {5} {6}', '{1} item{2} left': '{1} eitem ar ôl', '{1} · {2} · {3} · sent by {4}': '{1} · {2} · {3} · gan {4}' });
  const n = 40000;
  for (const bad of ['<!--'.repeat(n), '<!'.repeat(n), '<A'.repeat(n), `<A${'-'.repeat(n)}`, '<A"'.repeat(n), "<a '".repeat(n), '<head='.repeat(n), '<svg'.repeat(n), '<svg>'.repeat(n), `<script>${'</scrip'.repeat(n)}`, '<b>'.repeat(3000),
    `<p>Deliver to ${','.repeat(1400)}</p>`, `<p>Deliver to ${', '.repeat(700)}</p>`, `<p>${'1 item'.repeat(200)}</p>`, `<p>${' · '.repeat(400)}</p>`, `<p title="${' '.repeat(n)}">x</p>`]) {
    const t = Date.now(); w.translate(bad); const took = Date.now() - t;
    assert.ok(took < 1500, `${bad.slice(0, 12)}… took ${took} ms`);
  }
});

test('every site: the copies match, and each Welsh line keeps its marks and values', () => {
  for (const [a, list] of [['welsh.js', ['vesopa_web/src/welsh/welsh.js', 'vesopa_auth/src/welsh/welsh.js', 'vesopasoftware/server/welsh/welsh.cjs']], ['welsh-client.js', ['vesopa_web/src/welsh/welsh-client.js', 'vesopa_auth/src/welsh/welsh-client.js', 'vesopasoftware/server/welsh/welsh-client.js']]]) {
    const want = fs.readFileSync(path.join(__dirname, '..', a), 'utf8');
    for (const f of list) assert.equal(fs.readFileSync(path.join(ROOT, f), 'utf8'), want, `${f}: run python tool/sync_welsh.py`);
  }
  const marks = (s) => (s.match(/<\/?\d+\/?>|<br>/g) || []).sort().join(' ');
  for (const dir of ['vesopa_web/src/welsh', 'vesopa_auth/src/welsh', 'vesopasoftware/server/welsh', 'vesopa_go/web/cy']) for (const f of ['cy.json', 'cy-live.json']) {
    for (const [en, cy] of Object.entries(JSON.parse(fs.readFileSync(path.join(ROOT, dir, f), 'utf8')))) {
      assert.equal(marks(cy), marks(en), `${dir}: ${en}`);
      assert.equal(norm(cy), cy, `${dir}: spaces in ${en}`);
      for (const v of cy.match(/\{\d+\}/g) || []) assert.ok(en.includes(v), `${dir}: ${v} in ${en}`);
      // The sentence goes back into the page in its own order of open and close.
      const open = []; for (const m of cy.matchAll(/<(\/?)(\d+)>/g)) { if (m[1]) assert.equal(open.pop(), m[2], `${dir}: ${en}`); else open.push(m[2]); }
    }
  }
});

test('go.vesopa.com/cy matches its English pages', () => {
  const r = require('child_process').spawnSync(process.execPath, [path.join(ROOT, 'vesopa_go/tool/build_welsh_site.js'), '--check'], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

test('sitemaps of vesopasoftware.com list every page in both languages', () => {
  const dir = path.join(ROOT, 'vesopasoftware/site'); const xml = fs.readFileSync(path.join(dir, 'sitemap.xml'), 'utf8');
  for (const f of [...fs.readdirSync(dir), ...fs.readdirSync(path.join(dir, 'apps')).map((x) => `apps/${x}`)].filter((x) => x.endsWith('.html'))) {
    const p = f === 'index.html' ? '/' : `/${f.slice(0, -5)}`;
    for (const u of [`https://vesopasoftware.com${p}`, `https://vesopasoftware.com/cy${p}`]) assert.ok(xml.includes(`<loc>${u}</loc>`), u);
  }
});
