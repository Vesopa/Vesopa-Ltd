/**
 * Find anything, with AI (owner, 2026-12-10: "can we add AI in the search bar
 * so that if clients are searching anything wrong we can suggest pages").
 *
 *   POST /api/find/suggest  <- { q, pages: [{ view, title, where }] }
 *                           -> { views: [view, ...], ai: true|false }
 *
 * The page sends the pages this person can see; the model picks up to three
 * that answer what they typed, however it was spelled or worded. It can only
 * pick from that list, so it can never send anyone to a page they may not open.
 * DeepSeek when DEEPSEEK_API_KEY is set (as Vesopa AI uses), else Gemini when
 * GEMINI_API_KEY is set, else no AI and the page's own spelling help stands.
 */
const express = require('express');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');
const { requireAuth } = require('./auth');

const TIMEOUT = 6000;

function prompt(q, pages) {
  return [
    'You help the manager of a UK pub, bar or restaurant find the right page in their EPOS back office.',
    'They typed a search that may be misspelled, vague, or use their own words (e.g. "z reprot", "rota", "change the price of chips", "printer not working").',
    'Pick up to 3 pages from the list that best answer it, best first. Only use views from the list. If nothing fits, return an empty list.',
    'Answer JSON only: {"views": ["view", ...]}',
    `Pages (view | title | area):\n${pages.map((p) => `${p.view} | ${p.title} | ${p.where}`).join('\n')}`,
    `Search: ${q}`,
  ].join('\n');
}

async function askDeepSeek(text, key, fetchImpl) {
  const base = process.env.DEEPSEEK_API_BASE || 'https://api.deepseek.com';
  const res = await fetchImpl(`${base}/chat/completions`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` },
    body: JSON.stringify({ model: process.env.DEEPSEEK_MODEL || 'deepseek-chat', temperature: 0, max_tokens: 120, response_format: { type: 'json_object' }, messages: [{ role: 'user', content: text }] }),
    signal: AbortSignal.timeout(TIMEOUT),
  });
  if (!res.ok) throw new Error(`DeepSeek ${res.status}`);
  const body = await res.json();
  return JSON.parse(body.choices[0].message.content);
}

async function askGemini(text, key, fetchImpl) {
  const model = process.env.GEMINI_FIND_MODEL || 'gemini-flash-latest';
  const res = await fetchImpl(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key },
    body: JSON.stringify({ contents: [{ parts: [{ text }] }], generationConfig: { temperature: 0, maxOutputTokens: 200, responseMimeType: 'application/json' } }),
    signal: AbortSignal.timeout(TIMEOUT),
  });
  if (!res.ok) throw new Error(`Gemini ${res.status}`);
  const body = await res.json();
  const out = ((body.candidates || [])[0] || {}).content;
  return JSON.parse(((out && out.parts) || []).map((p) => p.text || '').join('') || '{}');
}

/** Up to three views from `pages` for `q`, or [] (and why not, in `ai`). */
async function suggest(q, pages, { fetchImpl = fetch, env = process.env } = {}) {
  const text = prompt(q, pages);
  let answer = null;
  if (env.DEEPSEEK_API_KEY) answer = await askDeepSeek(text, env.DEEPSEEK_API_KEY, fetchImpl);
  else if (env.GEMINI_API_KEY) answer = await askGemini(text, env.GEMINI_API_KEY, fetchImpl);
  else return { views: [], ai: false };
  const allowed = new Set(pages.map((p) => p.view));
  const views = [...new Set(((answer && answer.views) || []).map(String))].filter((v) => allowed.has(v)).slice(0, 3);
  return { views, ai: true };
}

function findAiRoutes({ secret, fetchImpl = fetch, env = process.env }) {
  const router = express.Router();
  const limit = rateLimit({
    windowMs: 60 * 1000, limit: 30, standardHeaders: true, legacyHeaders: false,
    keyGenerator: (req) => (req.user && req.user.sub ? `u${req.user.sub}` : ipKeyGenerator(req.ip)),
    message: { error: 'Too many searches. Try again in a minute.' },
  });
  // Public: only whether AI suggestions are switched on on this server, never a key.
  router.get('/find/config', (_req, res) => res.json({ ai: Boolean(env.DEEPSEEK_API_KEY || env.GEMINI_API_KEY), provider: env.DEEPSEEK_API_KEY ? 'deepseek' : env.GEMINI_API_KEY ? 'gemini' : null }));
  router.post('/find/suggest', requireAuth(secret), limit, express.json({ limit: '64kb' }), async (req, res) => {
    const q = String((req.body && req.body.q) || '').trim().slice(0, 120);
    const pages = Array.isArray(req.body && req.body.pages) ? req.body.pages.slice(0, 160)
      .map((p) => ({ view: String(p.view || '').slice(0, 40), title: String(p.title || '').slice(0, 60), where: String(p.where || '').slice(0, 60) }))
      .filter((p) => /^[a-z0-9_]+$/.test(p.view)) : [];
    if (q.length < 2 || !pages.length) return res.json({ views: [], ai: false });
    try {
      res.json(await suggest(q, pages, { fetchImpl, env }));
    } catch (e) {
      console.warn('[find-ai]', e.message);
      res.json({ views: [], ai: false });
    }
  });
  return router;
}

module.exports = { findAiRoutes, suggest };
