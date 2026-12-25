/**
 * Vesopa Readers (owner, 2026-12-25: "this device should be registered
 * properly on the admin ... we can see what public key every device is using,
 * and what they read last time ... do the OTA updates properly from the admin
 * without the help of any USB").
 *
 * The readers, their keys and what they read live in the back office
 * (vesopa_server/src/reader_admin.js); these pages show them and pass on what
 * an admin asks for. A page works without its script; public/readers.js adds
 * the live log, reading and writing a card, and the firmware upload.
 */
const express = require('express');

const ID = /^[A-Za-z0-9_-]{4,40}$/;
const ROLES = { till: 'Till: waits for Vesopa Go', checkin: 'Check-in: members at the door', clock: 'Staff clock: in and out', kiosk: 'Kiosk: says if a card is known' };
/** What a reader read, in words. */
const KINDS = {
  apple: 'Apple Wallet card', google: 'Google Wallet card', written: 'Written NFC card', card: 'NFC card or tag', secure: 'Secure tag', phone: 'Phone, no card of ours', bank: 'Bank card (test)', write: 'Card written', none: 'Nothing readable',
};
const OUTCOMES = { ok: ['green', 'Known'], approved: ['green', 'Approved (test)'], read: ['grey', 'Read'], unknown: ['amber', 'Not known'], refused: ['red', 'Refused'], error: ['red', 'Did not work'], declined: ['red', 'Declined'] };

module.exports = function readerPages(router, { signedIn, csrf, allow, page, flash, audit, epos }) {
  const see = [signedIn, allow('versions.manage', 'epos')];
  const change = [signedIn, csrf, allow('versions.manage', 'epos')];
  const idOf = (req) => (ID.test(String(req.params.id || '')) ? req.params.id : null);
  const words = { roleNames: ROLES, kinds: KINDS, outcomes: OUTCOMES };
  const record = (req, action, id, detail, ok = true) => audit.record({ actor: req.me.email, action: `reader.${action}`, app: 'epos', item: id, detail, ok });
  /** JSON for the page's own script; an upstream error keeps its words. */
  const api = (fn) => async (req, res) => {
    const id = req.params.id === undefined ? null : idOf(req);
    if (req.params.id !== undefined && !id) return res.status(404).json({ error: 'No such reader.' });
    try { res.json(await fn(req, id)); } catch (e) { res.status(e.status >= 400 && e.status < 500 ? e.status : 502).json({ error: String(e.message).replace(/^the back office: /i, '') }); }
  };
  /** A form: does it, says so, goes back to the reader. */
  const form = (fn) => async (req, res) => {
    const id = idOf(req);
    if (!id) return res.redirect(303, '/readers');
    try { flash(res, 'ok', await fn(req, id)); } catch (e) { flash(res, 'bad', e.message); }
    res.redirect(303, `/readers/${id}`);
  };

  router.get('/readers', ...see, async (req, res, next) => {
    try {
      let data = { readers: [], firmware: null, releases: [], policy: { version: 'none', from: '09:00', to: '23:00' } };
      let error = null;
      try { data = await epos.readers.list(req.me.email); } catch (e) { error = e.message; }
      page(req, res, 'readers', { title: 'Readers', ...data, error, ...words });
    } catch (e) { next(e); }
  });

  // Which version every registered reader runs, and the working hours outside which it takes it.
  router.post('/readers/policy', ...change, async (req, res) => {
    const b = req.body || {};
    try {
      const { policy } = await epos.readers.setPolicy({ version: b.version, from: b.from, to: b.to }, req.me.email);
      await record(req, 'policy', null, policy);
      const hours = policy.from === policy.to ? 'at any hour' : `outside ${policy.from} to ${policy.to}`;
      flash(res, 'ok', policy.version === 'none' ? 'Saved. Readers change version only when somebody presses Update.'
        : `Saved. Registered readers move to ${policy.version === 'newest' ? 'each new version' : policy.version} by themselves, ${hours} at their venue.`);
    } catch (e) { flash(res, 'bad', e.message); }
    res.redirect(303, '/readers');
  });

  router.post('/readers/update-all', ...change, async (req, res) => {
    try {
      const out = await epos.readers.updateAll(req.me.email);
      await record(req, 'update_all', null, out);
      const failed = out.readers.filter((r) => !r.ok);
      flash(res, failed.length ? 'bad' : 'ok', !out.readers.length ? 'Every registered reader that is online already has the newest version.'
        : `${out.started} reader${out.started === 1 ? '' : 's'} updating now, over the Wi-Fi.${failed.map((r) => ` ${r.reader_id}: ${r.error}`).join('')}`);
    } catch (e) { flash(res, 'bad', e.message); }
    res.redirect(303, '/readers');
  });

  // A signed release: the .bin is the body, latest.json rides in a header (public/readers.js).
  router.post('/readers/firmware', ...change, express.raw({ type: 'application/octet-stream', limit: '3mb' }), api(async (req) => {
    const out = await epos.readers.putFirmware(Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0), String(req.get('x-reader-release') || '').slice(0, 4000), req.me.email);
    await record(req, 'firmware', null, out.firmware && { version: out.firmware.version, sha256: out.firmware.sha256 });
    return out;
  }));

  router.get('/readers/:id', ...see, async (req, res, next) => {
    try {
      const id = idOf(req);
      if (!id) return res.redirect(303, '/readers');
      let data = null;
      let error = null;
      try { data = await epos.readers.one(id, req.me.email); } catch (e) {
        if (e.status === 404) { flash(res, 'bad', e.message); return res.redirect(303, '/readers'); }
        error = e.message;
      }
      page(req, res, 'reader', { title: 'Reader', heading: data ? data.reader.name || data.reader.reader_id : id, id, data, error, ...words });
    } catch (e) { next(e); }
  });

  router.post('/readers/:id/register', ...change, form(async (req, id) => {
    const { name, note } = req.body || {};
    await epos.readers.register(id, { name, note }, req.me.email);
    await record(req, 'register', id, { name, note });
    return `${name || id} is registered. It stays registered when it restarts, updates or moves venue.`;
  }));

  router.post('/readers/:id/settings', ...change, form(async (req, id) => {
    const b = req.body || {};
    const body = { name: b.name, note: b.note, role: b.role, buzzer: b.buzzer === '' ? null : Number(b.buzzer), auto_update: b.auto_update === '1' };
    await epos.readers.change(id, body, req.me.email);
    await record(req, 'settings', id, body);
    return 'Saved. The reader takes a new role or buzzer at once when it is online.';
  }));

  router.post('/readers/:id/update', ...change, form(async (req, id) => {
    const out = await epos.readers.update(id, req.me.email);
    await record(req, 'update', id, { to: out.update && out.update.version });
    return `Updating to ${out.update ? out.update.version : 'the newest version'} over the Wi-Fi. It takes about a minute: keep the reader plugged in.`;
  }));

  router.get('/readers/:id/live', ...see, api((req, id) => epos.readers.live(id, req.query.after, req.me.email)));
  router.get('/readers/:id/members', ...see, api((req, id) => epos.readers.members(id, req.query.q, req.me.email)));
  router.get('/readers/:id/jobs/:job', ...see, api((req, id) => epos.readers.job(id, req.params.job, req.me.email)));
  const json = express.json({ limit: '16kb' });
  router.post('/readers/:id/jobs', ...change, json, api((req, id) => epos.readers.read(id, req.me.email)));
  router.post('/readers/:id/jobs/:job/cancel', ...change, api((req, id) => epos.readers.cancel(id, req.params.job, req.me.email)));
  router.post('/readers/:id/write', ...change, json, api(async (req, id) => {
    const b = req.body || {};
    const body = b.erase === true ? { erase: true, replace: b.replace === true } : { holder_id: b.holder_id, office: b.office, name: b.name, replace: b.replace === true };
    const out = await epos.readers.write(id, body, req.me.email);
    await record(req, b.erase === true ? 'wipe_card' : 'write_card', id, { member: b.erase === true ? undefined : b.holder_id });
    return out;
  }));
};
module.exports.KINDS = KINDS;
