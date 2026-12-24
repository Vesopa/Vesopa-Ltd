/**
 * Welsh for vesopasoftware.com: https://vesopasoftware.com/cy/ and every page
 * under it, and the client portal for a client who reads in Welsh. The work is
 * done by ../welsh/welsh.cjs (canonical copy: shared/welsh/welsh.js); the Welsh
 * itself is ../welsh/cy.json (pages) and ../welsh/cy-live.json (what the
 * scripts, the notices and the form answers say). Staff pages stay in English.
 */
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { SITE_DIR, SERVER_DIR, config } from "./config.js";

const { createWelsh } = createRequire(import.meta.url)("../welsh/welsh.cjs");

/** Every .html page of site/, by its address: a new page has its Welsh address at once. */
const pages = (dir, at = "/") => fs.readdirSync(dir, { withFileTypes: true }).flatMap((f) =>
  f.isDirectory() && f.name === "apps" ? pages(path.join(dir, f.name), `${at}${f.name}/`)
    : f.name.endsWith(".html") ? [f.name === "index.html" ? at : at + f.name.slice(0, -5)] : []);
export const PUBLIC = new Set(pages(SITE_DIR));
const isPublic = (p) => PUBLIC.has(p);
const isNever = (p) => /^\/(api|webhooks|assets|css|js|portal\/(static|files|admin|ws))(\/|$)/.test(p) || /\.[a-z0-9]{2,11}$/i.test(p);

export const welsh = createWelsh({
  dict: path.join(SERVER_DIR, "welsh", "cy.json"),
  live: path.join(SERVER_DIR, "welsh", "cy-live.json"),
  isPublic,
  isNever,
  origin: () => (/localhost|127\.0\.0\.1/.test(config.baseUrl || "") ? "https://vesopasoftware.com" : config.baseUrl || "https://vesopasoftware.com").replace(/\/+$/, ""),
  own: ["bubble-text", "avatar", "nav-me-txt"],
  css: ".mark-right .lang-switch{text-decoration:none}"
    + "@media(max-width:760px){.mark-right .lang-switch .ls-full{display:none}.mark-right .lang-switch .ls-short{display:inline}}"
    + ".bar nav a.lang-switch{color:var(--lime)}"
    + ".topbar .lang-switch{font-size:.76rem;padding:.38rem .65rem;border:1px solid var(--rule);border-radius:var(--r);text-decoration:none;white-space:nowrap}.topbar .lang-switch:hover{border-color:var(--lime)}.nav-foot .nav-lang{display:none}"
    + "@media(max-width:820px){.topbar .lang-switch .ls-full{display:none}.topbar .lang-switch .ls-short{display:inline}}"
    // On a phone the top bar is full: the switch is in the menu, above Sign out.
    + "@media(max-width:560px){.topbar>.lang-switch{display:none}.nav-foot .nav-lang{display:flex;justify-content:center;margin-bottom:.5rem}}"
    + ".auth-card{position:relative}.auth-card>.lang-switch{position:absolute;top:1.25rem;right:1.25rem;font-size:.8rem;color:var(--lime);text-decoration:none}",
  places: [
    [/<span class="mark-right">/, (link, [all]) => `${all}\n    ${link("chip-btn")}`],
    [/(<header class="bar">[\s\S]*?)(\n\s*)(<\/nav>)/, (link, [, bar, gap, end]) => `${bar}${gap}  ${link()}${gap}${end}`],
    [/<span class="live" id="live"/, (link, [all]) => `${link()}\n\n  ${all}`],
    [/<form method="post" action="\/portal\/logout">/, (link, [all]) => `${link("nav-lang btn ghost small")}\n      ${all}`],
    [/<div class="auth-card">/, (link, [all]) => `${all}\n    ${link()}`],
  ],
});
