/**
 * Devices › Terminals: the Vesopa Reader card choice (2026-12-17), without a
 * browser. public/terminals.js is loaded in a sandbox with a fake page and api().
 *   - "Vesopa Reader" is offered on tills only where the venue has it, or when
 *     the till is already on it;
 *   - a till on Vesopa Reader shows its paired reader, or how to pair it;
 *   - Unpair calls DELETE /api/backoffice/vesopa-readers/:till and reloads.
 */
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

function makePage(responses) {
  const calls = [];
  const listeners = {};
  const box = {
    innerHTML: '',
    dataset: {},
    addEventListener(type, fn) { listeners[type] = fn; },
  };
  const els = { 'terminals-list': box, 'terminal-settings': { innerHTML: '' }, 'terminal-key-shown': { innerHTML: '' } };
  const sandbox = {
    console,
    encodeURIComponent,
    window: {},
    $: (id) => els[id] || null,
    esc: (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`),
    toast: (m) => calls.push(['toast', m]),
    confirmDialog: async () => true,
    api: async (p, opts = {}) => {
      calls.push([opts.method || 'GET', p]);
      const r = responses[`${opts.method || 'GET'} ${p}`];
      if (r instanceof Error) throw r;
      return typeof r === 'function' ? r() : r;
    },
  };
  vm.createContext(sandbox);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'public', 'terminals.js'), 'utf8'), sandbox);
  return { sandbox, box, calls, listeners };
}

const till = (over) => ({ id: 1, kind: 'till', number: 1, name: 'Bar', card_provider: '', ...over });

(async () => {
  // Not switched on: no Vesopa Reader on a till.
  {
    const p = makePage({
      'GET /terminals': { terminals: [till()], kinds: ['till'] },
      'GET /till-sites': [],
      'GET /backoffice/vesopa-readers': { allowed: false, links: [] },
    });
    await p.sandbox.loadTerminals();
    assert(!p.box.innerHTML.includes('value="vesopa"'), 'no Vesopa Reader where it is off');
    ok('Vesopa Reader is not offered where the venue does not have it');
  }

  // Older server without the route: page still renders.
  {
    const p = makePage({
      'GET /terminals': { terminals: [till()], kinds: ['till'] },
      'GET /till-sites': [],
      'GET /backoffice/vesopa-readers': new Error('Not found'),
    });
    await p.sandbox.loadTerminals();
    assert(p.box.innerHTML.includes('data-terminal-provider="1"'));
    assert(!p.box.innerHTML.includes('value="vesopa"'));
    ok('the page still loads when the readers route is missing');
  }

  // Switched on: offered on tills, never on Go.
  {
    const p = makePage({
      'GET /terminals': { terminals: [till(), { id: 2, kind: 'go', number: 2, name: 'Phone', card_provider: '' }], kinds: ['till', 'go'] },
      'GET /till-sites': [],
      'GET /backoffice/vesopa-readers': { allowed: true, links: [] },
    });
    await p.sandbox.loadTerminals();
    const html = p.box.innerHTML;
    assert.strictEqual((html.match(/value="vesopa"/g) || []).length, 1, 'once, on the till');
    assert(html.includes('>Vesopa Reader</option>'));
    ok('Vesopa Reader is offered on tills where it is switched on');
  }

  // Already on it but switched off: still shown and selected, with how to pair.
  {
    const p = makePage({
      'GET /terminals': { terminals: [till({ card_provider: 'vesopa' })], kinds: ['till'] },
      'GET /till-sites': [],
      'GET /backoffice/vesopa-readers': { allowed: false, links: [] },
    });
    await p.sandbox.loadTerminals();
    assert(p.box.innerHTML.includes('value="vesopa" selected'));
    assert(p.box.innerHTML.includes('Not paired yet'));
    assert(p.box.innerHTML.includes('Settings › Card payments › Vesopa Reader'));
    ok('a till already on Vesopa Reader keeps the choice and says how to pair');
  }

  // Paired Go, matched by till name; Unpair calls DELETE and reloads.
  {
    let links = [{ till_id: 'dev-abc', kind: 'go', device_id: 'go1', name: 'Bar phone', till_name: 'Bar', test_only: false }];
    const p = makePage({
      'GET /terminals': () => ({ terminals: [till({ card_provider: links.length ? 'vesopa' : '' })], kinds: ['till'] }),
      'GET /till-sites': [],
      'GET /backoffice/vesopa-readers': () => ({ allowed: true, links }),
      'DELETE /backoffice/vesopa-readers/dev-abc': () => { links = []; return { ok: true }; },
    });
    p.sandbox.bindTerminals();
    await p.sandbox.loadTerminals();
    assert(p.box.innerHTML.includes('Vesopa Go · Bar phone (Tap to Pay)'));
    assert(p.box.innerHTML.includes('data-terminal-unpair="dev-abc"'));
    const btn = { getAttribute: (n) => (n === 'data-terminal-unpair' ? 'dev-abc' : null) };
    await p.listeners.click({ target: { closest: (sel) => (sel === '[data-terminal-unpair]' ? btn : null) } });
    assert(p.calls.some(([m, u]) => m === 'DELETE' && u === '/backoffice/vesopa-readers/dev-abc'));
    assert(!p.box.innerHTML.includes('data-terminal-unpair'), 'reloaded without the link');
    ok('a paired Go shows as Tap to Pay and Unpair removes it');
  }

  // Paired hardware reader matched by device id; test-only label.
  {
    const p = makePage({
      'GET /terminals': { terminals: [till({ name: 'Front', device_id: 'dev-9', card_provider: 'vesopa' })], kinds: ['till'] },
      'GET /till-sites': [],
      'GET /backoffice/vesopa-readers': { allowed: true, links: [{ till_id: 'dev-9', kind: 'reader', device_id: 'r1', name: 'Bar reader', till_name: 'Other', test_only: true }] },
    });
    await p.sandbox.loadTerminals();
    assert(p.box.innerHTML.includes('Vesopa Reader · Bar reader — TEST payments only'));
    ok('a paired Reader box says its payments are tests');
  }

  // A link no row matches is listed so it can still be unpaired.
  {
    const p = makePage({
      'GET /terminals': { terminals: [till()], kinds: ['till'] },
      'GET /till-sites': [],
      'GET /backoffice/vesopa-readers': { allowed: true, links: [{ till_id: 'dev-x', kind: 'go', device_id: 'g', name: 'Phone', till_name: 'Back bar' }] },
    });
    await p.sandbox.loadTerminals();
    assert(p.box.innerHTML.includes('Back bar: Vesopa Go · Phone (Tap to Pay)'));
    assert(p.box.innerHTML.includes('data-terminal-unpair="dev-x"'));
    ok('a pairing no terminal row shows is listed with Unpair');
  }

  console.log(`terminals-vesopa-reader-ui: ${passed} passed`);
})().catch((e) => { console.error(e); process.exit(1); });
