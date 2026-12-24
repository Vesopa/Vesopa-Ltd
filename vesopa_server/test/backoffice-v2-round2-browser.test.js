/**
 * Back Office V2, the owner's second round (iPad and Android, 2026-12-17).
 * Headless Chrome against the demo stub (made-up data); SKIPPED when there is
 * no Chromium.
 *
 *   - Android phone: the top bar shows the page's name, Find as a round button,
 *     nothing cut short or pushed off the screen;
 *   - iPad: the pages column closes when the dimmed page is tapped, even by a
 *     finger that moves a little, and that tap presses nothing underneath;
 *   - a long list draws its first rows, grey rows at its end, and more before
 *     the end is reached;
 *   - a tour seen on another device is not shown again; a new one is kept
 *     with the person (PUT /dashboard/tours);
 *   - the tour's light follows its part when a phone's page scrolls;
 *   - one height per row: Screen Programming's bar and the Devices tools, the
 *     Live switch without a ring of its own;
 *   - Devices' "Latest changes" says each date once.
 */
const assert = require('assert');
const fs = require('fs');

const { launch, sleep } = require('./lib/chrome');
const { startStub, FIXTURES } = require('./lib/v2-demo-stub');

let passed = 0;
const check = async (name, fn) => { await fn(); passed++; console.log(`  ok  ${name}`); };
const ANDROID = 'Mozilla/5.0 (Linux; Android 14; SM-A146B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

async function main() {
  if (!fs.existsSync(FIXTURES)) { console.log('SKIP: no demo fixtures'); return; }
  const kept = { tours: ['products'], puts: [] };
  const server = await startStub(JSON.parse(fs.readFileSync(FIXTURES, 'utf8')), {
    'GET /api/dashboard/tours': () => ({ tours: kept.tours }),
    'PUT /api/dashboard/tours': (body) => { kept.puts.push(body); return { ok: true }; },
  });
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await launch('about:blank', { width: 360, height: 780 });
  if (!b) { console.log('SKIP backoffice-v2-round2-browser: no Chromium'); server.close(); return; }
  const { cdp } = b;
  const boot = async (to, w, h, { touch = false, mobile = false } = {}) => {
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile });
    await cdp.send('Emulation.setTouchEmulationEnabled', touch ? { enabled: true, maxTouchPoints: 5 } : { enabled: false });
    await cdp.send('Page.navigate', { url: `${base}/e2e-boot?to=${to}` });
    await sleep(400);
    await cdp.until(`return !!document.getElementById('v2-rail') && document.documentElement.dataset.viewShown === '1'`, { tries: 120 });
    await sleep(900);
  };
  const tap = async (x, y, drift = 0) => {
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
    for (let i = 1; i <= 3 && drift; i++) {
      await sleep(16);
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x, y: y + Math.round((drift * i) / 3) }] });
    }
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  };
  const open = async (view) => {
    await cdp.eval(`show('${view}', { userInitiated: true }); return 1`);
    await cdp.until(`const v = document.getElementById('view-${view}'); return v && !v.hidden && !v.classList.contains('is-loading')`, { tries: 80 });
    await sleep(900);
  };
  try {
    await cdp.send('Network.setUserAgentOverride', { userAgent: ANDROID, platform: 'Linux armv8l' });

    await check('Android phone: the bar shows the page name, Find as a round button, nothing cut off', async () => {
      await boot('/v2/products', 360, 780, { touch: true, mobile: true });
      const s = await cdp.eval(`const bar = document.getElementById('v2-bar'); const r = (n) => n ? n.getBoundingClientRect() : null;
        const area = bar.querySelector('.v2-crumb-area'); const find = r(document.getElementById('v2-find-open'));
        const out = [...bar.querySelectorAll('*')].filter((n) => { const q = n.getBoundingClientRect(); return q.width && (q.right > innerWidth + 1 || q.left < -1); }).length;
        return { area: area ? getComputedStyle(area).display : 'none', findW: Math.round(find.width), findH: Math.round(find.height), out, sw: bar.scrollWidth, w: innerWidth,
          title: bar.querySelector('.v2-crumb b').textContent };`);
      assert.strictEqual(s.area, 'none', 'the area name is on a phone bar');
      assert.ok(s.findW <= 44 && s.findH <= 44, `Find is ${s.findW} x ${s.findH}`);
      assert.strictEqual(s.out, 0, 'something in the bar is off the screen');
      assert.ok(s.sw <= s.w, `the bar is ${s.sw} wide on a ${s.w} screen`);
      assert.strictEqual(s.title, 'Products');
    });

    await check('a long list draws its first rows, grey rows at its end, and more before the end', async () => {
      const first = await cdp.eval(`const t = document.createElement('table'); t.id = 't-grow'; t.innerHTML = '<thead><tr><th>Name</th><th>Price</th></tr></thead><tbody></tbody>';
        document.getElementById('view-products').append(t);
        const rows = Array.from({ length: 230 }, (_, i) => ({ i }));
        growRows(t.tBodies[0], rows, (r) => '<tr data-n="' + r.i + '"><td>Item ' + r.i + '</td><td>£1.00</td></tr>');
        return { drawn: t.querySelectorAll('tr[data-n]').length, grey: t.querySelectorAll('tr.grow-more .grow-sk').length };`);
      assert.strictEqual(first.drawn, 40, `${first.drawn} rows drawn at first`);
      assert.strictEqual(first.grey, 3, 'no grey rows at the end');
      // Scroll until the last drawn row is a little way off: more must come first.
      await cdp.eval(`const t = document.getElementById('t-grow'); const last = t.querySelector('tr[data-n="39"]'); const m = document.querySelector('#app > main');
        const sc = getComputedStyle(m).overflowY === 'auto' || getComputedStyle(m).overflowY === 'scroll' ? m : document.scrollingElement;
        sc.scrollTop += last.getBoundingClientRect().top - innerHeight * 2; return 1;`);
      await sleep(500);
      const more = await cdp.eval(`return document.querySelectorAll('#t-grow tr[data-n]').length`);
      assert.ok(more > 40, `still ${more} rows with the end ${'two screens'} away`);
      // Drawn again (a push from a till): the rows already there stay.
      const again = await cdp.eval(`const tb = document.querySelector('#t-grow tbody');
        growRows(tb, Array.from({ length: 230 }, (_, i) => ({ i })), (r) => '<tr data-n="' + r.i + '"><td>Item ' + r.i + '</td><td>£1.00</td></tr>');
        return tb.querySelectorAll('tr[data-n]').length;`);
      assert.ok(again >= more, `a redraw dropped back to ${again} rows from ${more}`);
      const all = await cdp.eval(`const tb = document.querySelector('#t-grow tbody'); tb.growAll(); const n = tb.querySelectorAll('tr[data-n]').length; const g = tb.querySelectorAll('.grow-more').length; document.getElementById('t-grow').remove(); return { n, g };`);
      assert.deepStrictEqual(all, { n: 230, g: 0 });
    });

    await check('Products: "All" chooses every product shown, drawn yet or not', async () => {
      const s = await cdp.eval(`const box = document.getElementById('prod-pick-all'); box.checked = true; box.dispatchEvent(new Event('change', { bubbles: true }));
        const n = productPicks.size, want = visibleProducts().length; box.checked = false; box.dispatchEvent(new Event('change', { bubbles: true })); return { n, want };`);
      assert.ok(s.want > 0 && s.n === s.want, JSON.stringify(s));
    });

    await check("a tour seen on another device is not shown; a new one is kept with the person", async () => {
      await cdp.eval(`localStorage.setItem('vesopa.v2.tourInTests', '1'); return 1`);
      await open('stock');
      await open('products');
      await sleep(1800);
      assert.strictEqual(await cdp.eval(`return !!document.querySelector('.v2-tour')`), false, 'the Products tour showed again');
      await open('customers');
      await cdp.until(`return !!document.querySelector('.v2-tour .v2-tour-card h3')`, { tries: 40 });
      await sleep(300);
      assert.ok(kept.puts.some((p) => p && Array.isArray(p.tours) && p.tours.includes('customers')), `not kept: ${JSON.stringify(kept.puts)}`);
    });

    await check("the tour's light follows its part when a phone's page scrolls", async () => {
      // On to a part lower down the page.
      for (let i = 0; i < 6; i++) {
        const y = await cdp.eval(`const h = document.querySelector('.v2-tour-hole'); return h ? new DOMMatrix(getComputedStyle(h).transform).f : -1`);
        if (y > 200) break;
        await cdp.eval(`const b = [...document.querySelectorAll('.v2-tour-acts .btn')].find((x) => /Next|Done/.test(x.textContent)); if (b && /Next/.test(b.textContent)) b.click(); return 1`);
        await sleep(1100);
      }
      const before = await cdp.eval(`return new DOMMatrix(getComputedStyle(document.querySelector('.v2-tour-hole')).transform).f`);
      assert.ok(before > 70, `no part lower down (${before})`);
      await cdp.eval(`const m = document.querySelector('#app > main'); m.scrollTop += 60; return 1`);
      await sleep(400);
      const after = await cdp.eval(`return new DOMMatrix(getComputedStyle(document.querySelector('.v2-tour-hole')).transform).f`);
      assert.ok(Math.abs((before - after) - 60) <= 3, `the light moved ${before - after} px for 60 px of scrolling`);
      await cdp.eval(`document.querySelector('.v2-tour-skip, .v2-tour-acts .btn.primary').click(); return 1`);
      await sleep(400);
    });

    await cdp.send('Network.setUserAgentOverride', { userAgent: 'Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1', platform: 'iPad' });

    await check('iPad: tapping the dimmed page closes the pages, a moving finger too, and presses nothing under it', async () => {
      await boot('/v2/run-report', 1080, 810, { touch: true });
      for (const drift of [0, 14]) {
        const at = await cdp.eval(`const b = document.querySelector('.v2-area[data-area="menu"]').getBoundingClientRect(); return { x: Math.round(b.left + b.width / 2), y: Math.round(b.top + b.height / 2) }`);
        await tap(at.x, at.y);
        await sleep(500);
        assert.strictEqual(await cdp.eval(`return document.body.classList.contains('v2-panel-open')`), true, 'the pages did not open');
        await cdp.eval(`window.__under = 0; document.querySelector('#app > main').addEventListener('click', () => { window.__under++; }, { once: true }); return 1`);
        await tap(760, 500, drift);
        await sleep(600);
        const s = await cdp.eval(`return { open: document.body.classList.contains('v2-panel-open'), under: window.__under }`);
        assert.strictEqual(s.open, false, `the pages stayed open (finger moved ${drift} px)`);
        assert.strictEqual(s.under, 0, 'the tap went through to the page');
      }
    });

    await check("one height per row: Screen Programming's bar, the Devices tools, Live without a ring", async () => {
      await open('screens');
      const sp = await cdp.eval(`const vis = (n) => n.getBoundingClientRect().height > 2 && getComputedStyle(n).display !== 'none';
        const bar = document.querySelector('#view-screens .sp-bar');
        const ctl = [...bar.querySelectorAll('select, input[type="number"], .btn, .sp-surface, label.check')].filter(vis);
        return [...new Set(ctl.map((n) => Math.round(n.getBoundingClientRect().height)))];`);
      assert.deepStrictEqual(sp, [44], `Screen Programming's bar: heights ${sp}`);
      await open('devices');
      const dv = await cdp.eval(`const t = document.querySelector('#view-devices .dv-hero-tools'); const live = t.querySelector('.dv-live');
        const hs = [...t.querySelectorAll(':scope > .btn, :scope > .dv-live, .dv-find input')].map((n) => Math.round(n.getBoundingClientRect().height));
        return { hs: [...new Set(hs)], ring: getComputedStyle(live).borderTopWidth };`);
      assert.deepStrictEqual(dv.hs, [44], `Devices tools: heights ${dv.hs}`);
      assert.strictEqual(dv.ring, '0px', 'Live has a ring of its own');
    });

    await check('Devices: "Latest changes" says each date once', async () => {
      const lines = await cdp.eval(`return [...document.querySelectorAll('#dv-recent li')].map((li) => ({ when: li.querySelector('.dv-when').textContent, all: li.textContent }))`);
      assert.ok(lines.length, 'no latest changes in the demo');
      for (const l of lines) {
        assert.ok(/^[\d/,: ]+$/.test(l.when.trim()), `the time reads "${l.when}"`);
        const dates = l.all.match(/\d{2}\/\d{2}\/\d{4}/g) || [];
        assert.ok(dates.length <= 1, `the date is there ${dates.length} times: "${l.all}"`);
      }
    });

    await check('Customers: one face per row, on a wide list and on cards', async () => {
      for (const [w, h, mobile] of [[1440, 900, false], [390, 844, true]]) {
        await cdp.send('Emulation.setTouchEmulationEnabled', mobile ? { enabled: true, maxTouchPoints: 5 } : { enabled: false });
        await cdp.send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile });
        await open('customers');
        await sleep(600);
        const faces = await cdp.eval(`return [...document.querySelectorAll('#customers > tr[data-customer]')].slice(0, 5).map((tr) =>
          [...tr.querySelectorAll('.cust-face')].filter((n) => n.getBoundingClientRect().width > 2 && getComputedStyle(n).display !== 'none' && getComputedStyle(n).opacity !== '0').length)`);
        assert.ok(faces.length && faces.every((n) => n === 1), `${w}px: faces per row ${faces}`);
      }
    });
  } finally {
    await b.close();
    server.close();
  }
  console.log(`backoffice-v2-round2-browser: ${passed} passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
