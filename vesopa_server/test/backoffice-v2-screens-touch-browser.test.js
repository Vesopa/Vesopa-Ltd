/**
 * Screen Programming on an iPad (owner's recording, 2026-12-15: "create
 * another Screen Programming page, so that we can access with the iPad and
 * Android"). Headless Chrome, touch, against the demo stub; SKIPPED when there
 * is no Chromium.
 *
 *   - pressing Screen Programming on a touch screen keeps the editor in the
 *     page: no window of its own, no handover card, no Own window key;
 *   - the grid comes before the venue-wide choices, and the help speaks of taps;
 *   - tapping a key slides its settings up from the bottom, inside the screen,
 *     with Done; Done puts them away;
 *   - on a desktop the editor is as it was: grid and settings side by side.
 */
const assert = require('assert');
const fs = require('fs');

const { launch, sleep } = require('./lib/chrome');
const { startStub, FIXTURES } = require('./lib/v2-demo-stub');

let passed = 0;
const check = async (name, fn) => { await fn(); passed++; console.log(`  ok  ${name}`); };

async function main() {
  if (!fs.existsSync(FIXTURES)) { console.log('SKIP: no demo fixtures'); return; }
  const server = await startStub(JSON.parse(fs.readFileSync(FIXTURES, 'utf8')));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await launch(`${base}/e2e-boot?to=/v2/`, { width: 1440, height: 900 });
  if (!b) { console.log('SKIP backoffice-v2-screens-touch-browser: no Chromium'); server.close(); return; }
  const { cdp } = b;
  try {
    await cdp.until(`return !!document.getElementById('v2-rail')`, { tries: 100 });
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 1366, deviceScaleFactor: 1, mobile: false });
    await cdp.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
    await sleep(300);

    await check('pressing Screen Programming on a touch screen keeps the editor in the page', async () => {
      await cdp.eval(`window.__opened = 0; window.open = () => { window.__opened++; return null; }; return 1`);
      await cdp.eval(`show('screens', { userInitiated: true }); return 1`);
      await cdp.until(`return !document.getElementById('view-screens').hidden && !!document.querySelector('#sp-grid > *')`, { tries: 80 });
      await sleep(900);
      const s = await cdp.eval(`return { opened: window.__opened, handed: document.body.classList.contains('sp-handed-over'),
        popout: getComputedStyle(document.getElementById('sp-popout')).display, grid: document.getElementById('sp-grid').getBoundingClientRect().width };`);
      assert.strictEqual(s.opened, 0, 'a window was opened');
      assert.strictEqual(s.handed, false, 'the tab handed the editor over');
      assert.strictEqual(s.popout, 'none', 'the Own window key shows on a touch screen');
      assert.ok(s.grid > 500, `the grid is ${s.grid} px wide`);
    });

    await check('the grid comes before the venue-wide choices, and the help speaks of taps', async () => {
      const s = await cdp.eval(`const y = (sel) => document.querySelector(sel).getBoundingClientRect().top;
        return { grid: y('#sp-grid'), defaults: y('#view-screens .sp-defaults'), hint: document.getElementById('sp-hint').textContent };`);
      assert.ok(s.grid < s.defaults, `grid at ${s.grid}, defaults at ${s.defaults}`);
      assert.ok(/^Tap a key/.test(s.hint.trim()) && !/Ctrl/.test(s.hint), s.hint);
    });

    await check('tapping a key slides its settings up, inside the screen, with Done; Done puts them away', async () => {
      const at = await cdp.eval(`const c = [...document.querySelectorAll('#sp-grid > *')].find((x) => x.textContent.trim() && x.getBoundingClientRect().width > 20);
        c.scrollIntoView({ block: 'center' }); const r = c.getBoundingClientRect(); return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) };`);
      await sleep(300);
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [at] });
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
      await sleep(900);
      const s = await cdp.eval(`const c = document.querySelector('.v2-sp-selcard'); const r = c.getBoundingClientRect(); const d = c.querySelector('.v2-sp-done');
        return { open: document.body.classList.contains('v2-sp-sheet'), pos: getComputedStyle(c).position, top: r.top, bottom: r.bottom, left: r.left,
          vh: innerHeight, done: d && getComputedStyle(d).display, title: document.getElementById('sp-sel-title').textContent };`);
      assert.ok(s.open && s.pos === 'fixed', JSON.stringify(s));
      assert.ok(s.bottom <= s.vh && s.top > s.vh * 0.4 && s.left >= 76, `the sheet is not in the lower part of the screen: ${JSON.stringify(s)}`);
      assert.ok(s.done && s.done !== 'none', 'no Done');
      assert.ok(!/Nothing selected/.test(s.title), s.title);
      await cdp.clickOn('.v2-sp-done');
      await sleep(500);
      assert.strictEqual(await cdp.eval(`return document.body.classList.contains('v2-sp-sheet')`), false, 'Done left the sheet up');
    });

    await check('on a desktop the editor is as it was: grid and settings side by side', async () => {
      await cdp.send('Emulation.setTouchEmulationEnabled', { enabled: false });
      await cdp.send('Emulation.setDeviceMetricsOverride', { width: 1600, height: 1000, deviceScaleFactor: 1, mobile: false });
      await sleep(600);
      const cols = await cdp.eval(`return getComputedStyle(document.querySelector('#view-screens .sp-layout')).gridTemplateColumns.split(' ').length;`);
      assert.strictEqual(cols, 2, `${cols} column(s)`);
    });
  } finally {
    await b.close();
    server.close();
  }
  console.log(`${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
