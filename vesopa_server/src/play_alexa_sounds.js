/**
 * "Order sounds": a bell for each new order on an Echo with no screen, such as
 * an Echo Pop or Dot (owner, 2026-12-23: "echo pop should provide sounds only").
 *
 * Alexa gives a skill no way to make a silent Echo ring. So the Echo plays an
 * audio stream from here, as it would a radio station: silence, with the bell
 * put into it when a new order reaches the kitchen board. "Alexa, stop" ends
 * it. While it plays, that Echo is not the one for music.
 *
 *   GET /play/alexa/sounds/<token>/live.mp3   the stream (play_alexa.js)
 *
 * The token names one Echo of one venue. The stream ends when that Echo is
 * unlinked or given something else to do.
 *
 * Every frame of both sounds is FRAME bytes and stands alone
 * (tools/make_order_sound.py), so frames can follow each other in any order.
 */
'use strict';

const fs = require('fs');
const path = require('path');

const FRAME = 144;
const FRAME_MS = 24;
const TICK_MS = 240;
const AHEAD_MS = 2000; // what the Echo holds before it plays, and so the delay
const STUCK_BYTES = 256 * 1024; // it stopped reading long ago
const DIR = path.join(__dirname, '..', 'public', 'play-assets', 'sounds');

const frames = (name) => {
  const b = fs.readFileSync(path.join(DIR, name));
  return Array.from({ length: Math.floor(b.length / FRAME) }, (_, i) => b.subarray(i * FRAME, (i + 1) * FRAME));
};

/** `waiting(office)` gives the ids of the orders on the kitchen board. */
function createSounds({ waiting, now = () => Date.now(), log = console }) {
  const streams = new Set(); // { office, id, res, started, sent, next }
  const known = new Map(); // office -> Set of order ids already rung for
  let order = null;
  let quiet = null;
  let timer = null;

  function end(s) {
    if (!streams.delete(s)) return;
    try { s.res.end(); } catch { /* it has gone */ }
    if (![...streams].some((x) => x.office === s.office)) known.delete(s.office);
    if (!streams.size) { clearInterval(timer); timer = null; }
  }

  function tick() {
    for (const s of streams) {
      if (s.res.writableLength > STUCK_BYTES) { end(s); continue; }
      const due = Math.floor((now() - s.started + AHEAD_MS) / FRAME_MS);
      const out = [];
      for (; s.sent < due; s.sent++) out.push(s.next.shift() || quiet[s.sent % quiet.length]);
      if (out.length) s.res.write(Buffer.concat(out));
    }
  }

  async function open(office, id, res) {
    order ||= frames('order.mp3');
    quiet ||= frames('quiet.mp3');
    for (const s of streams) if (s.id === id) end(s); // the Echo began again
    if (!known.has(office)) known.set(office, new Set(await waiting(office).catch(() => [])));
    if (res.destroyed) return;
    res.status(200).set({ 'Content-Type': 'audio/mpeg', 'Cache-Control': 'no-store, no-transform', 'X-Accel-Buffering': 'no', 'Accept-Ranges': 'none' });
    const s = { office, id, res, started: now(), sent: 0, next: [] };
    streams.add(s);
    res.on('close', () => end(s));
    res.on('error', () => end(s));
    timer ||= setInterval(tick, TICK_MS);
    if (timer.unref) timer.unref();
    tick();
  }

  /** Something moved on the venue's kitchen board: ring if an order is new. */
  async function look(office) {
    const before = known.get(office);
    if (!before) return;
    let ids;
    try { ids = await waiting(office); } catch (e) { if (log.warn) log.warn('[alexa] order sounds', e.message); return; }
    if (!known.has(office)) return;
    const fresh = ids.some((x) => !before.has(x));
    for (const x of ids) before.add(x);
    if (fresh) for (const s of streams) if (s.office === office && !s.next.length) s.next.push(...order);
  }

  return {
    open, look,
    playing: (id) => [...streams].some((s) => s.id === id),
    stop: (id) => { for (const s of streams) if (s.id === id) end(s); },
  };
}

module.exports = { createSounds, FRAME, FRAME_MS };
