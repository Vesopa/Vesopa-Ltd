/**
 * Find anything, with AI (src/find_ai.js): the model may only pick from the
 * pages the person can see; no key, no AI; a failure is "no suggestion", never an error.
 */
const assert = require('assert');
const { suggest } = require('../src/find_ai');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const pages = [
  { view: 'devices', title: 'Devices', where: 'Devices & Apps' },
  { view: 'idle', title: 'Till & Printers', where: 'Till Setup' },
];
const reply = (views) => async () => ({ ok: true, json: async () => ({ choices: [{ message: { content: JSON.stringify({ views }) } }] }) });

async function main() {
  console.log('Find anything: AI suggestions\n');
  assert.deepStrictEqual(await suggest('printer broken', pages, { env: {} }), { views: [], ai: false });
  ok('no key: no AI, and the page\'s own spelling help stands');

  let sent = null;
  const fetchImpl = async (url, init) => { sent = { url, body: JSON.parse(init.body) }; return reply(['idle', 'users', 'devices', 'idle'])(); };
  const r = await suggest('my printer is broken', pages, { env: { DEEPSEEK_API_KEY: 'k' }, fetchImpl });
  assert.deepStrictEqual(r, { views: ['idle', 'devices'], ai: true });
  assert.ok(/chat\/completions$/.test(sent.url) && sent.body.messages[0].content.includes('idle | Till & Printers'));
  ok('the model picks from this person\'s pages only; anything else it names is dropped');

  let gem = null;
  const gemini = async (url, init) => { gem = url; return { ok: true, json: async () => ({ candidates: [{ content: { parts: [{ text: '{"views":["devices"]}' }] } }] }) }; };
  assert.deepStrictEqual(await suggest('till wont start', pages, { env: { GEMINI_API_KEY: 'g' }, fetchImpl: gemini }), { views: ['devices'], ai: true });
  assert.ok(/generativelanguage\.googleapis\.com/.test(gem));
  ok('Gemini when there is no DeepSeek key');

  await assert.rejects(suggest('x', pages, { env: { DEEPSEEK_API_KEY: 'k' }, fetchImpl: async () => ({ ok: false, status: 500 }) }));
  ok('a failed call is reported to the route, which answers "no suggestion"');

  {
    const express = require('express');
    const http = require('http');
    const { findAiRoutes } = require('../src/find_ai');
    const web = express();
    web.use('/api', findAiRoutes({ secret: 's', env: { DEEPSEEK_API_KEY: 'secret-key' } }));
    const srv = await new Promise((r) => { const x = web.listen(0, '127.0.0.1', () => r(x)); });
    const body = await new Promise((resolve) => http.get({ host: '127.0.0.1', port: srv.address().port, path: '/api/find/config' }, (res) => { let d = ''; res.on('data', (c) => (d += c)); res.on('end', () => resolve(d)); }));
    srv.close();
    assert.deepStrictEqual(JSON.parse(body), { ai: true, provider: 'deepseek' });
    assert.ok(!body.includes('secret-key'));
    ok('a public check says whether AI is on, never the key');
  }

  console.log(`\n${passed} checks passed`);
}
main().catch((e) => { console.error(e); process.exit(1); });
