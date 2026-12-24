/**
 * Every dine-in call the back office makes reaches a real server route.
 *
 * WHY THIS EXISTS
 *
 * public/dinein.js saved an item's allergens with PUT /api/dine-in/items/:id.
 * The server has only ever served /api/dinein/items/:id, so the request fell
 * through to a 404 and "Allergens saved" was never true. Nothing caught it:
 * the browser code and the routes are tested separately, and a path typed one
 * way on one side and another way on the other passes both.
 *
 * So this reads every api('/dinein...') call in the back office's scripts,
 * builds a concrete URL from it (anything computed becomes "1"), and sends it,
 * with the call's own method, to the real dine-in router with no token. A route
 * that exists answers 401 from its sign-in check; one that does not answers
 * 404. No database is needed: nothing gets past the sign-in check.
 */
const assert = require('assert');
const fs = require('fs');
const http = require('http');
const path = require('path');
const express = require('express');

const { dineinRoutes } = require('../src/dinein');

const SCRIPTS = ['public/dinein.js', 'public/app.js'];

let passed = 0;
async function check(name, fn) {
  try {
    await fn();
    passed++;
    console.log(`  ok  ${name}`);
  } catch (e) {
    console.error(`  FAIL  ${name}`);
    console.error(`        ${e.message}`);
    process.exitCode = 1;
  }
}

/**
 * The text of the call's arguments, from just after `api(` to its closing
 * bracket, split at the top-level commas. Strings and template literals are
 * skipped over, so a comma or bracket inside one does not count.
 */
function callArgs(src, start) {
  const args = [];
  let depth = 0;
  let cur = '';
  for (let i = start; i < src.length; i++) {
    const c = src[i];
    if (c === "'" || c === '"' || c === '`') {
      let j = i + 1;
      while (j < src.length && src[j] !== c) {
        if (src[j] === '\\') j++;
        j++;
      }
      cur += src.slice(i, j + 1);
      i = j;
      continue;
    }
    if (c === '(' || c === '[' || c === '{') depth++;
    if (c === ')' || c === ']' || c === '}') {
      if (depth === 0) {
        args.push(cur.trim());
        return args;
      }
      depth--;
    }
    if (c === ',' && depth === 0) {
      args.push(cur.trim());
      cur = '';
      continue;
    }
    cur += c;
  }
  throw new Error('unclosed api( call at ' + start);
}

/**
 * A concrete URL from a path expression such as
 *   '/dinein/sections/' + id + '/items'   or   `/dinein/items/${made.id}`.
 * Literal pieces are kept; anything computed stands in as "1".
 */
function concrete(expr) {
  const pieces = [];
  let depth = 0;
  let cur = '';
  for (let i = 0; i < expr.length; i++) {
    const c = expr[i];
    if (c === "'" || c === '"' || c === '`') {
      let j = i + 1;
      while (j < expr.length && expr[j] !== c) {
        if (expr[j] === '\\') j++;
        j++;
      }
      cur += expr.slice(i, j + 1);
      i = j;
      continue;
    }
    if (c === '(') depth++;
    if (c === ')') depth--;
    if (c === '+' && depth === 0) {
      pieces.push(cur.trim());
      cur = '';
      continue;
    }
    cur += c;
  }
  pieces.push(cur.trim());
  return pieces
    .map((p) => {
      const q = p[0];
      if ((q === "'" || q === '"' || q === '`') && p[p.length - 1] === q) {
        const body = p.slice(1, -1);
        return q === '`' ? body.replace(/\$\{[^}]*\}/g, '1') : body;
      }
      return '1';
    })
    .join('');
}

function dineinCalls() {
  const calls = [];
  for (const file of SCRIPTS) {
    const src = fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
    const re = /\bapi\(\s*(['"`])\/dine/g;
    let m;
    while ((m = re.exec(src))) {
      const open = m.index + m[0].indexOf('(') + 1;
      const [first, options = ''] = callArgs(src, open);
      const method = (/\bmethod:\s*['"](\w+)['"]/.exec(options) || [])[1] || 'GET';
      const line = src.slice(0, m.index).split('\n').length;
      calls.push({ where: `${file}:${line}`, method: method.toUpperCase(), url: '/api' + concrete(first) });
    }
  }
  return calls;
}

function send(server, method, url) {
  return new Promise((resolve, reject) => {
    const req = http.request(
      { port: server.address().port, method, path: url, headers: { 'Content-Type': 'application/json' } },
      (res) => {
        res.resume();
        res.on('end', () => resolve(res.statusCode));
      }
    );
    req.on('error', reject);
    req.end(method === 'GET' || method === 'DELETE' ? undefined : '{}');
  });
}

(async () => {
  console.log('\nEvery dine-in call the back office makes has a route\n');

  const calls = dineinCalls();
  const pool = {
    query: async () => [[]],
    execute: async () => [[]],
  };
  const app = express();
  app.use(express.json());
  app.use(dineinRoutes({ pool, broadcast() {}, secret: 'test-secret' }));
  app.use((req, res) => res.status(404).json({ error: 'no such route' }));
  const server = await new Promise((resolve) => {
    const s = app.listen(0, () => resolve(s));
  });

  try {
    await check('the scripts make dine-in calls at all (the reader still finds them)', async () => {
      assert.ok(calls.length >= 20, `found only ${calls.length} api('/dinein...') calls`);
      assert.ok(
        calls.some((c) => c.method === 'PUT' && /^\/api\/dinein\/items\/1$/.test(c.url)),
        'the allergen save (PUT /dinein/items/:id) was not found'
      );
    });

    for (const c of calls) {
      await check(`${c.method} ${c.url}  (${c.where})`, async () => {
        const status = await send(server, c.method, c.url);
        assert.notStrictEqual(status, 404, `no server route answers ${c.method} ${c.url}`);
        assert.strictEqual(status, 401, `expected the route's sign-in check (401), got ${status}`);
      });
    }
  } finally {
    server.close();
  }

  console.log(`\n${passed} passed${process.exitCode ? ', some FAILED' : ''}\n`);
})();
