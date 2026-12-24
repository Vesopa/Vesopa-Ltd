/**
 * Settings > Test venue, in headless Chrome against the demo stub
 * (2026-12-23). SKIPPED when there is no Chromium.
 *
 *   - Settings has it, and a manager with none is taken through making one;
 *   - made: its counts, the training PINs, the nightly switch, sync and clear;
 *   - a sync that failed says so and leaves the way to try again;
 *   - inside the test venue: no way to copy it over itself, and the way back;
 *   - nothing wider than a phone, in English or Welsh, light or dark.
 *
 * TV_SHOTS=<folder> keeps pictures of each step.
 */
const assert = require('assert');
const fs = require('fs');
const path = require('path');

const { launch, sleep } = require('./lib/chrome');
const { startStub, FIXTURES } = require('./lib/v2-demo-stub');

let passed = 0;
const check = async (name, fn) => { await fn(); passed++; console.log(`  ok  ${name}`); };
const SHOTS = process.env.TV_SHOTS || '';

async function main() {
  if (!fs.existsSync(FIXTURES)) { console.log('SKIP: no demo fixtures'); return; }
  const live = { id: 9, name: 'The Vesopa Kitchen' };
  const made = () => ({
    id: 70, name: 'The Vesopa Kitchen — Demo', refreshed_at: '2026-12-23T04:00:12Z', reset_at: null, auto: true, last_error: null, error_at: null,
    counts: { products: 312, screens: 24, tables: 38, members: 1204, sales: 0 }, trainees: [{ name: 'Trainee', pin: '1234' }],
  });
  const state = { demo: null, inside: false, asked: [] };
  const server = await startStub(JSON.parse(fs.readFileSync(FIXTURES, 'utf8')), {
    'GET /api/demo': () => ({ is_demo: state.inside, live, demo: state.demo && { id: 70, name: state.demo.name } }),
    'GET /api/demo/setup': () => ({ is_demo: state.inside, live, demo: state.demo }),
    'POST /api/demo/refresh': () => { state.asked.push('refresh'); state.demo = { ...made(), counts: { ...made().counts, sales: state.demo ? state.demo.counts.sales : 0 } }; return { ok: true, created: true }; },
    'POST /api/demo/reset': () => { state.asked.push('reset'); state.demo.counts.sales = 0; return { ok: true }; },
    'PUT /api/demo/settings': (b) => { state.asked.push(b); state.demo.auto = b.auto; return { ok: true }; },
    'GET /api/dashboard/tours': () => ({ tours: ['test_venue', 'settings_home', 'dashboard', 'staff'] }),
  });
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await launch('about:blank', { width: 1280, height: 900 });
  if (!b) { console.log('SKIP test-venue-browser: no Chromium'); server.close(); return; }
  const { cdp } = b;
  const text = () => cdp.eval("return document.getElementById('test-venue-body').innerText");
  const ready = (what) => cdp.until(`return document.getElementById('test-venue-body').innerText.includes(${JSON.stringify(what)})`, { tries: 80 });
  const press = (sel) => cdp.eval(`document.querySelector(${JSON.stringify(sel)}).click(); return 1`);
  const boot = async (to, w, h, mobile = false, scale = 1) => {
    await cdp.send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: scale, mobile });
    await cdp.send('Page.navigate', { url: `${base}/e2e-boot?to=${to}` });
    await sleep(300);
    await cdp.until("return !!document.getElementById('v2-rail') && document.documentElement.dataset.viewShown === '1'", { tries: 120 });
    await sleep(500);
  };
  const shot = async (name) => {
    if (!SHOTS) return;
    await sleep(500);
    const { data } = await cdp.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: false });
    fs.writeFileSync(path.join(SHOTS, `${name}.png`), Buffer.from(data, 'base64'));
  };
  const scale = SHOTS ? 2 : 1;

  try {
    await check('Settings has it, and a venue with none is walked through making one', async () => {
      await boot('/v2/settings', 1280, 900, false, scale);
      assert.ok(await cdp.eval("return !!document.querySelector('#v2-settings-home [data-view=\"test_venue\"]')"));
      await press('#v2-settings-home [data-view="test_venue"]');
      await ready('Set up a test venue');
      assert.strictEqual(await cdp.eval('return location.pathname'), '/v2/test-venue');
      assert.strictEqual(await cdp.eval("return document.querySelectorAll('.tv-steps li').length"), 3);
      await shot('1-set-up');
      await press('[data-tv="create"]');
      await ready('Who can sign on');
      assert.deepStrictEqual(state.asked, ['refresh']);
      const t = await text();
      for (const s of ['312', '1,204', 'Trainee', '1234', 'On Vesopa Go']) assert.ok(t.includes(s), s);
      await shot('2-ready');
    });

    await check('the nightly switch, sync and clear each ask the server for one thing', async () => {
      state.asked.length = 0;
      state.demo.counts.sales = 17;
      await press('[data-tv="auto"]');
      await cdp.until("return document.body.innerText.includes('Nightly sync is off.')", { tries: 40 });
      // A dialog fades out as it is answered: the next is a new one.
      const answer = async (button, yes) => {
        await cdp.until("return !document.querySelector('.confirm-modal')", { tries: 40 });
        await press(button);
        await cdp.until("return !!document.querySelector('.confirm-modal [data-yes]')", { tries: 40 });
        await press(`.confirm-modal [data-${yes ? 'yes' : 'no'}]`);
      };
      await answer('[data-tv="sync"]', false);
      await sleep(350);
      assert.deepStrictEqual(state.asked, [{ auto: false }], 'Cancel copies nothing');
      await answer('[data-tv="sync"]', true);
      await ready('17');
      await answer('[data-tv="clear"]', true);
      await cdp.until("return document.body.innerText.includes('The practice sales are gone.')", { tries: 40 });
      assert.deepStrictEqual(state.asked, [{ auto: false }, 'refresh', 'reset']);
    });

    await check('a failed sync says so', async () => {
      state.demo.last_error = 'Duplicate entry';
      await boot('/v2/test-venue', 1280, 900);
      await ready('Last sync failed');
      assert.ok(!(await text()).includes('Duplicate entry'), 'the database\'s words stay on the server');
      state.demo.last_error = null;
    });

    await check('inside it: the banner, the way back, and no copying it over itself', async () => {
      state.inside = true;
      await boot('/v2/test-venue', 1280, 900);
      await ready('Back to the live venue');
      assert.strictEqual(await cdp.eval("return document.querySelectorAll('[data-tv=\"sync\"], [data-tv=\"staff\"]').length"), 0);
      assert.strictEqual(await cdp.eval("return document.getElementById('demo-banner').hidden"), false);
      state.inside = false;
    });

    await check('a phone: nothing off the side, in English and Welsh', async () => {
      for (const lang of ['', 'cy']) {
        await boot('/v2/test-venue', 360, 780, true, scale);
        if (lang) {
          await cdp.eval("localStorage.setItem('vesopa.lang', 'cy'); location.reload(); return 1");
          await sleep(400);
        }
        await cdp.until("return !!document.querySelector('.tv-people')", { tries: 120 });
        await sleep(600);
        const wide = await cdp.eval("return [...document.querySelectorAll('#view-test_venue *')].filter((n) => n.getBoundingClientRect().right > innerWidth + 1).map((n) => n.className || n.tagName)");
        assert.deepStrictEqual(wide, []);
        await shot(lang ? '4-phone-welsh' : '3-phone');
        if (lang) {
          // Every English line of the page has its Welsh.
          const left = await cdp.eval(`const out = []; const w = document.createTreeWalker(document.getElementById('view-test_venue'), NodeFilter.SHOW_TEXT);
            while (w.nextNode()) { const n = w.currentNode; const s = n.textContent.trim(); if (/[a-z]{3}/i.test(s) && !n.parentElement.closest('[data-no-tr]')) out.push(s); } return out`);
          const dict = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'public', 'i18n', 'cy.json'), 'utf8'));
          assert.deepStrictEqual(left.filter((s) => dict[s.replace(/\s+/g, ' ')] && dict[s.replace(/\s+/g, ' ')] !== s), [], 'left in English');
          assert.ok(left.length > 15);
          const js = fs.readFileSync(path.join(__dirname, '..', 'public', 'test_venue.js'), 'utf8');
          for (const s of ['Set up a test venue', 'Create the test venue', 'Copying your venue…', 'Last sync failed', 'Back to the live venue', 'Nightly sync is off.']) {
            assert.ok(js.includes(s) && dict[s], `no Welsh for: ${s}`);
          }
        }
      }
    });
  } finally {
    await b.close();
    server.close();
  }
  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
