/**
 * Scrolling down vesopaepos.com on an iPad or a phone (owner, 2026-12-25: "once I
 * go down the iPad scrollbar y showing again breaking things"): the page stays as
 * wide as the screen, nothing moves as pictures arrive, and nothing on it has a
 * scrollbar of its own. On the home page a photo that loaded late pushed the page
 * 68px past the side of an iPad and hid the words beside it.
 *
 *     node --test test/ipad-scroll.test.js
 *
 * Needs Playwright's Chromium; skipped where it is not installed. No database, no internet.
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const net = require('node:net');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');

let chromium = null;
try { ({ chromium } = require('playwright')); } catch { /* skipped below */ }

const PAGES = ['/', '/cy/', '/download', '/pricing', '/hardware'];
// A phone; iPad mini, iPad, Air and Pro held upright; the same iPads on their side.
const SCREENS = [[390, 760], [744, 1050], [820, 1100], [1024, 1290], [1024, 690], [1194, 750]];

const freePort = () => new Promise((ok) => { const s = net.createServer().listen(0, () => { const { port } = s.address(); s.close(() => ok(port)); }); });

async function site(t) {
  const port = await freePort();
  const logs = fs.mkdtempSync(path.join(os.tmpdir(), 'vesopa-web-'));
  const app = spawn(process.execPath, [path.join(__dirname, '..', 'src', 'server.js')], {
    cwd: logs, // no .env from here
    env: { PATH: process.env.PATH, PORT: port, DB_HOST: '127.0.0.1', DB_PORT: 1, DB_USER: 'none', DB_PASSWORD: 'none', DB_NAME: 'none', SESSION_SECRET: 'test', ACTIVITY_LOG_DIR: logs, BLOG_IMG_CACHE: logs, BLOG_FEED_PING: '0' },
    stdio: 'ignore',
  });
  t.after(() => { app.kill(); fs.rmSync(logs, { recursive: true, force: true }); });
  const base = `http://127.0.0.1:${port}`;
  for (let i = 0; i < 80; i++) {
    if (await fetch(`${base}/health`).then((r) => r.ok, () => false)) return base;
    await new Promise((ok) => setTimeout(ok, 100));
  }
  throw new Error('the site did not start');
}

test('an iPad or a phone scrolls down one steady page', { skip: chromium ? false : 'Playwright is not installed' }, async (t) => {
  const base = await site(t);
  const browser = await chromium.launch();
  t.after(() => browser.close());

  const visit = async (url, [width, height]) => {
    const page = await browser.newPage({ viewport: { width, height }, isMobile: true, hasTouch: true });
    await page.route((u) => u.origin !== base, (r) => r.abort());
    await page.goto(`${base}${url}?season=off`, { waitUntil: 'load' });
    const seen = await page.evaluate(async () => {
      const root = document.documentElement;
      const at = () => [root.scrollWidth, root.scrollHeight];
      const start = at();
      // As far as each picture, so all of them load whatever the browser's own margin is.
      for (let y = 0; y < root.scrollHeight; y += innerHeight / 2) {
        scrollTo({ top: y, behavior: 'instant' });
        await new Promise((ok) => setTimeout(ok, 60));
      }
      await Promise.all([...document.images].filter((i) => i.offsetParent && !i.complete).map((i) => new Promise((ok) => { i.onload = ok; i.onerror = ok; setTimeout(ok, 4000); })));
      const quotes = [];
      if (typeof change_user_review === 'function') {
        for (let i = 1; i <= 6; i++) { change_user_review(i); await new Promise((ok) => setTimeout(ok, 30)); quotes.push(root.scrollHeight); } // eslint-disable-line no-undef
      }
      const scrollers = [...document.querySelectorAll('body *')].filter((e) => e.tagName !== 'TEXTAREA' && /auto|scroll/.test(getComputedStyle(e).overflowY) && e.scrollHeight > e.clientHeight).map((e) => e.className);
      return { start, end: at(), quotes: [...new Set(quotes)], scrollers };
    });
    await page.close();
    const where = `${url} at ${width}x${height}`;
    assert.equal(seen.end[0], width, `${where}: the page is ${seen.end[0]}px wide`);
    assert.ok(Math.abs(seen.end[1] - seen.start[1]) <= 2, `${where}: the page went from ${seen.start[1]}px to ${seen.end[1]}px tall while it was read`);
    assert.ok(seen.quotes.length <= 1, `${where}: the page moves as the quotes come round: ${seen.quotes}`);
    assert.deepEqual(seen.scrollers, [], `${where}: scrolls inside the page`);
  };

  const jobs = PAGES.flatMap((url) => SCREENS.map((screen) => [url, screen]));
  await Promise.all([1, 2, 3, 4].map(async () => { while (jobs.length) await visit(...jobs.shift()); }));
});

test('the page behind the open menu stays where it was', { skip: chromium ? false : 'Playwright is not installed' }, async (t) => {
  const base = await site(t);
  const browser = await chromium.launch();
  t.after(() => browser.close());
  for (const [width, height] of [[390, 760], [820, 1100], [1024, 600]]) {
    const page = await browser.newPage({ viewport: { width, height }, isMobile: true, hasTouch: true, reducedMotion: 'reduce' });
    await page.route((u) => u.origin !== base, (r) => r.abort());
    await page.goto(`${base}/?season=off`, { waitUntil: 'load' });
    const cdp = await page.context().newCDPSession(page);
    // A finger up the middle of the screen, held still before it lifts, so nothing is left gliding.
    const drag = async () => {
      const finger = (type, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x: width / 2, y }] });
      await finger('touchStart', height * 0.7);
      for (let i = 1; i <= 10; i++) { await finger('touchMove', height * (0.7 - i * 0.05)); await page.waitForTimeout(12); }
      await page.waitForTimeout(100);
      await finger('touchMove', height * 0.2 - 1);
      await finger('touchEnd');
      await page.waitForTimeout(150);
    };
    const at = () => page.evaluate(() => Math.round(scrollY));
    const where = `${width}x${height}`;
    await drag();
    const start = await at();
    assert.ok(start > 0, `${where}: a finger scrolls the page`);
    await page.click('.header .menu_mobile_button');
    await drag();
    await drag();
    assert.equal(await at(), start, `${where}: the page moved behind the menu`);
    await page.setViewportSize({ width: 1194, height: 834 }); // turned on its side, the menu is gone
    const turned = await at();
    await drag();
    assert.ok(await at() > turned, `${where}: the page is stuck once turned`);
    await page.setViewportSize({ width, height });
    await page.click('.header_mobile_heading .menu_mobile_button');
    const closed = await at();
    await drag();
    assert.ok(await at() > closed, `${where}: the page is stuck once the menu is closed`);
    await page.close();
  }
});

test('the columns at the foot of the page do not run into each other', { skip: chromium ? false : 'Playwright is not installed' }, async (t) => {
  const base = await site(t);
  const browser = await chromium.launch();
  t.after(() => browser.close());
  await Promise.all(['/', '/cy/'].map(async (url) => {
    const page = await browser.newPage({ isMobile: true, hasTouch: true });
    await page.route((u) => u.origin !== base, (r) => r.abort());
    for (const width of [701, 744, 820, 834, 1000, 1024]) {
      await page.setViewportSize({ width, height: 1100 });
      await page.goto(`${base}${url}?season=off`, { waitUntil: 'domcontentloaded' });
      const closest = await page.evaluate(() => {
        const words = [...document.querySelectorAll('.footer_link')].map((a) => { const r = document.createRange(); r.selectNodeContents(a); return r.getBoundingClientRect(); });
        let gap = Infinity;
        for (const a of words) for (const b of words) if (b.left > a.left && a.top < b.bottom && b.top < a.bottom) gap = Math.min(gap, b.left - a.right);
        return Math.round(gap);
      });
      assert.ok(closest >= 16, `${url} at ${width}: two links are ${closest}px apart`);
    }
  }));
  const page = await browser.newPage();
  await page.goto(base, { waitUntil: 'domcontentloaded' });
  assert.equal(await page.locator('.footer_download_store:not([href])').count(), 0, 'a store badge that goes nowhere');
});
