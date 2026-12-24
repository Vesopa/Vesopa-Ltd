/**
 * Every HTTP route the back office server answers, written to
 * docs/BACKOFFICE-API.md (owner, 2026-12-09: "note every API").
 *
 *     node tool/api-inventory.js            write the file
 *     node tool/api-inventory.js --check    fail if it is out of date
 *
 * Read from the code, not kept by hand: each `router.<method>(...)` and
 * `app.<method>(...)` in src/, with the guards named in the same call, where
 * each module is mounted (src/server.js), whether a back office page calls it
 * (public/*.js), and the permission the server now checks for it
 * (src/permission_gate.js). The text above the tables is the part a person
 * writes: docs/BACKOFFICE-API.head.md.
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { ruleFor } = require('../src/permission_gate');

const ROOT = path.join(__dirname, '..');
const SRC = path.join(ROOT, 'src');
const OUT = path.join(ROOT, '..', 'docs', 'BACKOFFICE-API.md');
const HEAD = path.join(ROOT, '..', 'docs', 'BACKOFFICE-API.head.md');

// Guards, by the names the modules give them, and what each means.
const GUARDS = [
  // A terminal token when one is sent, else the office named (src/till_guard.js).
  [/\btillToken\b/, 'device if sent'],
  [/\b(requireAdmin|adminOnly|admin|requireAdminRole)\b/, 'admin'],
  [/\bguard\(\s*'([a-z_.]+)'\s*\)|\bmay(?:Edit|View|EditPeople)?\b|accessGuard/, 'session + key'],
  [/\b(auth|requireAuth\(\w*\)|signedIn|venue|backOffice|linkApprover|access)\b/, 'session'],
  [/\b(terminal|requireTerminal\(\w*\)|tillAuth|tillIdentity|who|appAuth|till)\b/, 'device'],
  [/\b(kitchen|requireKitchen\(\w*\))\b/, 'kitchen'],
  [/\b(requireDevice\(\w*\)|device|kioskAuth|reader|readerAuth|requireReader)\b/, 'device'],
  [/\b(requireCustomer|customer|member)\b/, 'customer'],
  [/\b(partner|partnerAuth|giftKey|serviceKey)\b/, 'partner key'],
];

function splitArgs(s) {
  const out = [];
  let depth = 0;
  let cur = '';
  let quote = null;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (quote) {
      cur += c;
      if (c === '\\') { cur += s[++i]; continue; }
      if (c === quote) quote = null;
      continue;
    }
    if (c === '"' || c === "'" || c === '`') { quote = c; cur += c; continue; }
    if ('([{'.includes(c)) depth++;
    if (')]}'.includes(c)) {
      if (depth === 0) { out.push(cur); return out; }
      depth--;
    }
    if (c === ',' && depth === 0) { out.push(cur); cur = ''; continue; }
    cur += c;
  }
  out.push(cur);
  return out;
}

/**
 * The values a loop variable takes: `for (const name of ['a', 'b'])`,
 * `for (const [name, x] of [['a', 1], ...])`, or programming.js's
 * `crud('name', ...)` factory, whose first argument is `path`.
 */
function valuesOf(text, name) {
  const plain = text.match(new RegExp(`for \\(const ${name} of \\[([^\\]]*)\\]`));
  if (plain) return [...plain[1].matchAll(/'([^']+)'/g)].map((m) => m[1]);
  const pair = text.match(new RegExp(`for \\(const \\[${name},[^\\]]*\\] of \\[((?:\\[[^\\]]*\\],?\\s*)+)\\]`));
  if (pair) return [...pair[1].matchAll(/\[\s*'([^']+)'/g)].map((m) => m[1]);
  if (name === 'path' && /function crud\(path/.test(text)) return [...text.matchAll(/\bcrud\('([^']+)'/g)].map((m) => m[1]);
  return [];
}

function routesIn(file) {
  const text = fs.readFileSync(file, 'utf8');
  const out = [];
  const re = /\b(router|app|r|pages|sub|api|admin|till|kiosk|web|publicRouter|routes)\.(get|post|put|patch|delete|all)\(/g;
  let m;
  while ((m = re.exec(text))) {
    const args = splitArgs(text.slice(m.index + m[0].length, m.index + m[0].length + 4000));
    if (args.length < 2) continue;
    const first = args[0].trim();
    let paths = [];
    if (/^['"`]/.test(first)) paths = [first.slice(1, -1)];
    else if (first.startsWith('[')) paths = [...first.matchAll(/['"`]([^'"`]+)['"`]/g)].map((x) => x[1]);
    else if (first.startsWith('/')) paths = [first.replace(/\s+/g, ' ')];
    else continue;
    // A path built from a constant of this file (`${BASE}/venues`).
    paths = paths.flatMap((p) => {
      const expanded = p.replace(/\$\{([A-Z_]+)\}/g, (all, name) => {
        const c = text.match(new RegExp(`const ${name}\\s*=\\s*'([^']*)'`));
        return c ? c[1] : all;
      });
      // Stock is mounted three times: the back office, the till, the kitchen (stock.js `prefix`).
      if (expanded.includes('${prefix}')) {
        return [['', '/api', null], ['/till', '', 'device'], ['/kitchen', '/api', 'kitchen']]
          .map(([v, at, who]) => ({ at, who, p: expanded.replace('${prefix}', v) }));
      }
      // Made in a loop: each value the loop takes.
      const loop = expanded.match(/\$\{([a-z]+)\}/);
      if (loop) {
        const values = valuesOf(text, loop[1]);
        if (values.length) return values.map((v) => ({ at: null, who: null, p: expanded.replace(loop[0], v) }));
      }
      return [{ at: null, who: null, p: expanded }];
    });
    const middle = args.slice(1, -1).join(' ');
    let auth = 'public';
    let key = null;
    for (const [rx, label] of GUARDS) {
      const g = middle.match(rx);
      if (g) {
        auth = label;
        if (label === 'session + key') {
          const k = middle.match(/'([a-z_]+\.[a-z_.]+)'/);
          key = k ? k[1] : null;
        }
        break;
      }
    }
    const line = text.slice(0, m.index).split('\n').length;
    for (const { at, who, p } of paths) out.push({ method: m[2].toUpperCase(), path: p, at, auth: who || auth, key: who ? null : key, line });
  }
  return out;
}

/** module file -> where server.js mounts what it exports */
function mounts() {
  const server = fs.readFileSync(path.join(SRC, 'server.js'), 'utf8');
  const required = {};
  for (const m of server.matchAll(/const\s+(\{[^}]+\}|\w+)\s*=\s*require\('\.\/([a-z_0-9]+)'\)/g)) {
    const names = m[1].startsWith('{') ? m[1].slice(1, -1).split(',').map((x) => x.split(':').pop().trim()) : [m[1]];
    for (const n of names) if (n) required[n] = m[2];
  }
  const out = {};
  for (const m of server.matchAll(/app\.use\(\s*'([^']+)'\s*,\s*(\w+)/g)) {
    const mod = required[m[2]];
    if (mod) (out[mod] = out[mod] || new Set()).add(m[1]);
  }
  for (const m of server.matchAll(/app\.use\(\s*(\w+)\s*\(/g)) {
    const mod = required[m[1]];
    if (mod) (out[mod] = out[mod] || new Set()).add('/');
  }
  return out;
}

function frontEnd() {
  const dir = path.join(ROOT, 'public');
  return fs.readdirSync(dir).filter((f) => f.endsWith('.js')).map((f) => fs.readFileSync(path.join(dir, f), 'utf8')).join('\n');
}

/** Does a back office page call this route? By the path's fixed start. */
function calledByPage(fe, full) {
  if (!full.startsWith('/api/')) return false;
  const rel = full.slice(4);
  const fixed = rel.split('/:')[0].replace(/\/$/, '');
  if (fixed.length < 3) return false;
  return fe.includes(`'${fixed}`) || fe.includes(`\`${fixed}`) || fe.includes(`"${fixed}`) || fe.includes(`/api${fixed}`);
}

function build() {
  const mount = mounts();
  const fe = frontEnd();
  const files = fs.readdirSync(SRC).filter((f) => f.endsWith('.js')).sort();
  const sections = [];
  let total = 0;
  let bo = 0;
  for (const f of files) {
    const routes = routesIn(path.join(SRC, f));
    if (!routes.length) continue;
    const mod = f.replace(/\.js$/, '');
    const prefixes = mod === 'server' ? ['/'] : [...(mount[mod] || new Set(['?']))];
    const prefix = prefixes.length === 1 && prefixes[0] !== '/' && prefixes[0] !== '?' ? prefixes[0] : '';
    const rows = routes.map((r) => {
      const at = r.at != null ? r.at : prefix;
      const full = r.path.startsWith('/^') ? r.path : `${at}${r.path}`.replace(/\/{2,}/g, '/');
      const rule = full.startsWith('/api/') ? ruleFor(r.method, full.slice(4)) : null;
      const page = calledByPage(fe, full);
      if (page) bo++;
      return { ...r, full, page, rule };
    });
    total += rows.length;
    sections.push({ mod, file: `vesopa_server/src/${f}`, prefixes, rows });
  }
  const md = [];
  md.push(`<!-- Generated by vesopa_server/tool/api-inventory.js from the code; the text above the tables is docs/BACKOFFICE-API.head.md. Do not edit the tables by hand. -->`);
  md.push(fs.existsSync(HEAD) ? fs.readFileSync(HEAD, 'utf8').trim() : '# Back office API');
  md.push('');
  md.push(`## Every route, by module`);
  md.push('');
  md.push(`${total} routes in ${sections.length} modules. ${bo} are called by back office pages.`);
  md.push('');
  md.push('Columns:');
  md.push('');
  md.push('- **Who**: the guard named on the route:');
  md.push('  - `session`: a back office sign-in');
  md.push('  - `session + key`: a sign-in with that permission');
  md.push('  - `admin`: the platform admin, or admin.vesopa.com\'s service key');
  md.push('  - `device`: a till, Go, kiosk, display or reader token');
  md.push('  - `kitchen`: a kitchen screen');
  md.push('  - `customer`: a loyalty app member');
  md.push('  - `partner key`: a partner integration');
  md.push('  - `public`: no guard on the route (it may check something inside, such as a signature or a code)');
  md.push("- **Page**: a back office page's code names this path. A path the page builds in code (such as `/reorder` on the simple lists) can show blank.");
  md.push('- **Server checks**: the permission `src/permission_gate.js` requires of a back office user with a role. `open` means any signed-in user of the venue.');
  md.push('');
  for (const s of sections) {
    md.push(`### ${s.mod}`);
    md.push('');
    md.push(`\`${s.file}\`, mounted at ${s.prefixes.map((p) => (p === '?' ? 'its own paths' : `\`${p}\``)).join(', ')}.`);
    md.push('');
    md.push('| Method | Path | Who | Page | Server checks |');
    md.push('|---|---|---|---|---|');
    for (const r of s.rows) {
      const checks = r.rule ? (r.rule.keys ? r.rule.keys.join(' or ') : 'open') : (r.key ? `${r.key} (route)` : '');
      md.push(`| ${r.method} | \`${r.full.replace(/\|/g, '\\|')}\` | ${r.key ? `session + \`${r.key}\`` : r.auth} | ${r.page ? 'yes' : ''} | ${checks} |`);
    }
    md.push('');
  }
  return md.join('\n') + '\n';
}

const text = build();
if (process.argv.includes('--check')) {
  const now = fs.existsSync(OUT) ? fs.readFileSync(OUT, 'utf8') : '';
  if (now.replace(/\r/g, '') !== text) {
    console.error('docs/BACKOFFICE-API.md is out of date: run node vesopa_server/tool/api-inventory.js');
    process.exit(1);
  }
  console.log('docs/BACKOFFICE-API.md is up to date');
} else {
  fs.writeFileSync(OUT, text);
  console.log(`wrote ${path.relative(process.cwd(), OUT)}`);
}
