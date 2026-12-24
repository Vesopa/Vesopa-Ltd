'use strict';
// Addresses are checked before a code or invitation is sent (owner, 2026-12-12).
const test = require('node:test');
const assert = require('node:assert/strict');
const { canReceiveMail, noMailMessage, _cache } = require('../src/mail_domain');
const { normaliseEmail } = require('../src/normalise');

const err = (code) => Object.assign(new Error(code), { code });
const fake = (table) => ({
  resolveMx: async (d) => { const v = table[d] && table[d].mx; if (v instanceof Error) throw v; if (!v) throw err('ENODATA'); return v; },
  resolve4: async (d) => { const v = table[d] && table[d].a; if (!v) throw err('ENODATA'); return v; },
  resolve6: async () => { throw err('ENODATA'); },
});

test('a domain with a mail server can receive mail; one that does not exist cannot', async () => {
  _cache.clear();
  const r = fake({ 'onzep.uk': { mx: [{ exchange: 'mx.onzep.uk', priority: 10 }] }, 'onzap.uk': { mx: err('ENOTFOUND') } });
  assert.equal(await canReceiveMail('joni@onzep.uk', { resolver: r }), true);
  assert.equal(await canReceiveMail('joni@onzap.uk', { resolver: r }), false);
  assert.match(noMailMessage('joni@onzap.uk'), /mail server for onzap\.uk/);
});

test('no MX but an address record is enough (implicit MX); a null MX is not', async () => {
  _cache.clear();
  const r = fake({ 'a.example': { a: ['1.2.3.4'] }, 'nomail.example': { mx: [{ exchange: '.', priority: 0 }] } });
  assert.equal(await canReceiveMail('x@a.example', { resolver: r }), true);
  assert.equal(await canReceiveMail('x@nomail.example', { resolver: r }), false);
});

test('DNS that does not answer is unknown, never a refusal', async () => {
  _cache.clear();
  const r = fake({ 'slow.example': { mx: err('ETIMEOUT') } });
  assert.equal(await canReceiveMail('x@slow.example', { resolver: r }), null);
});

test('pasted junk is not an email address', () => {
  assert.equal(normaliseEmail('//mail.vesopa.com%0Aoni.dnj@onzep.uk'), null);
  assert.equal(normaliseEmail('info@@pontardawerfcvesopa.com'), null);
  assert.equal(normaliseEmail('x@exa_mple.com'), null);
  assert.equal(normaliseEmail('Joni.DNJ@onzep.uk'), 'joni.dnj@onzep.uk');
  assert.equal(normaliseEmail('first-last_1@my-shop.co.uk'), 'first-last_1@my-shop.co.uk');
});
