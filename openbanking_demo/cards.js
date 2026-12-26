// A card tapped on a Vesopa Reader, checked against a TEST account (owner,
// 2026-12-25). No card holds its balance, so a card is linked once to an account
// at Open Banking's Model Bank; after that every tap asks the bank, live, for
// that account's balance (AISP) and "is there enough for this?" (CBPII).
//
// The Vesopa back office sends a code of its own for the card, never a number.
// Links are kept in cards.json in OB_DIR: the bank's tokens for test accounts,
// readable by this app only.
'use strict';
const crypto = require('node:crypto');
const fs = require('node:fs');
const { createClient, BankError } = require('./client');

const LINK_MS = 15 * 60e3;
const MOST = 200;
/** Which balance to show, best first: v4.0's codes, then v3.1's words. */
const BALANCES = ['ITAV', 'InterimAvailable', 'CLAV', 'ClosingAvailable', 'FWAV', 'ForwardAvailable', 'ITBD', 'InterimBooked', 'CLBD', 'ClosingBooked'];
const pounds = (minor) => (minor / 100).toFixed(2);

function createCards({ config, signingKey, http, log = () => {}, file }) {
  const c = { ...config, ...config.cards };
  const client = createClient({ config: c, signingKey, http, log });
  const aisp = config.pisp_url.replace(/pisp$/, 'aisp');
  const cbpii = config.pisp_url.replace(/pisp$/, 'cbpii');

  let links = {};
  try { links = JSON.parse(fs.readFileSync(file, 'utf8')); } catch (e) { if (e.code !== 'ENOENT') throw e; }
  const save = () => {
    fs.writeFileSync(`${file}.new`, JSON.stringify(links), { mode: 0o600 });
    fs.renameSync(`${file}.new`, file);
  };

  /** Pages waiting to be opened: code -> { card, label, until }; and people at the bank: cookie -> what we asked. */
  const offers = new Map();
  const waiting = new Map();
  const tidy = () => {
    const t = Date.now();
    for (const m of [offers, waiting]) for (const [k, v] of m) if (v.until < t) m.delete(k);
  };

  /** The page where this card can be linked, for a quarter of an hour. */
  function offer(card, label) {
    tidy();
    if (offers.size >= MOST) throw new BankError('Too many cards are being linked');
    const code = crypto.randomBytes(16).toString('base64url');
    offers.set(code, { card, label, until: Date.now() + LINK_MS });
    return code;
  }
  const offered = (code) => { tidy(); return offers.get(code) || null; };

  const ours = async (scope) => (await client.token({ grant_type: 'client_credentials', scope })).access_token;
  const kept = (t) => ({ access: t.access_token, refresh: t.refresh_token || null, until: Date.now() + (Number(t.expires_in) || 300) * 1000 });
  async function send(stage, scope, consentId, rest) {
    const { url, wait } = await client.sendToBank(consentId, scope);
    const sid = crypto.randomBytes(32).toString('hex');
    waiting.set(sid, { ...rest, ...wait, stage, until: Date.now() + LINK_MS });
    return { sid, url };
  }

  /** First permission: the balance. */
  async function start(code) {
    const o = offered(code);
    if (!o) throw new BankError('This link has run out');
    const r = await client.api('balance consent', 'POST', `${aisp}/account-access-consents`, await ours('accounts'),
      { Data: { Permissions: ['ReadAccountsDetail', 'ReadBalances'] }, Risk: {} });
    if (!r.Data?.ConsentId) throw new BankError('No consent from the test bank');
    return send('balance', 'accounts', r.Data.ConsentId, { card: o.card, label: o.label, code });
  }

  const has = (sid) => waiting.has(sid);

  /** Back from the bank: after the balance, on to the second permission; after that, done. */
  async function finish(sid, answer) {
    const w = waiting.get(sid);
    waiting.delete(sid);
    if (!w || w.until < Date.now()) throw new BankError('This page has expired');
    const code = await client.answered(answer, w);
    if (w.stage === 'funds') {
      const link = links[w.card];
      if (code === null || !link || link.account.id !== w.account) {
        return { ok: false, title: 'Only the balance is linked', text: `Taps of ${w.label} show the balance. Link it again to allow the "is there enough?" check too.` };
      }
      link.funds = { consent: w.consentId, ...kept(await client.token({ grant_type: 'authorization_code', code, redirect_uri: c.redirect_uri })) };
      save();
      return { ok: true, title: `${w.label} is linked`, text: 'Tap it on the Vesopa Reader to see the test balance. You can close this page.' };
    }
    if (code === null) return { ok: false, title: 'Not linked', text: 'The test bank was not allowed to share the account. You can try again.' };
    const tokens = kept(await client.token({ grant_type: 'authorization_code', code, redirect_uri: c.redirect_uri }));
    const list = (await client.api('accounts', 'GET', `${aisp}/accounts`, tokens.access)).Data?.Account || [];
    // The funds check needs a UK account number.
    const sorted = (a) => [a.Account].flat().find((x) => /SortCodeAccountNumber$/.test(x?.SchemeName || ''));
    const account = list.find((a) => sorted(a) && a.Currency === 'GBP') || list.find(sorted) || list[0];
    if (!account) throw new BankError('The test bank shared no account');
    const number = sorted(account);
    if (!links[w.card] && Object.keys(links).length >= MOST) throw new BankError('Too many cards are linked');
    links[w.card] = {
      label: w.label, at: new Date().toISOString(), balance: tokens, funds: null,
      account: { id: account.AccountId, end: String(number?.Identification || '').slice(-4) },
    };
    save();
    offers.delete(w.code);
    if (!number) return { ok: true, title: `${w.label} is linked`, text: 'Taps show the balance. This account cannot answer "is there enough?".' };
    const r = await client.api('funds consent', 'POST', `${cbpii}/funds-confirmation-consents`, await ours('fundsconfirmations'), {
      Data: { DebtorAccount: { SchemeName: number.SchemeName, Identification: number.Identification, ...(number.Name ? { Name: number.Name } : {}) } },
    });
    const next = await send('funds', 'fundsconfirmations', r.Data?.ConsentId, { card: w.card, label: w.label, account: account.AccountId });
    return { ok: true, title: 'Balance linked', text: 'One more approval, so the bank can also answer "is there enough?".', next: next.url, sid: next.sid };
  }

  /** A token that still works, renewed when it has run out: one renewal at a time, as each uses up the last. */
  const renewing = new Map();
  function access(card, part, force = false) {
    const t = links[card][part];
    if (!force && t.until > Date.now() + 20e3) return Promise.resolve(t.access);
    const name = `${card} ${part}`;
    if (!renewing.has(name)) {
      renewing.set(name, (async () => {
        if (!t.refresh) throw Object.assign(new BankError('The access has ended'), { ended: true });
        let r;
        try { r = await client.token({ grant_type: 'refresh_token', refresh_token: t.refresh }); } catch (e) {
          throw e.status >= 400 && e.status < 500 ? Object.assign(e, { ended: true }) : e;
        }
        Object.assign(t, kept(r), r.refresh_token ? {} : { refresh: t.refresh });
        save();
        return t.access;
      })().finally(() => renewing.delete(name)));
    }
    return renewing.get(name);
  }
  /** Asks with the token we have, and once more with a new one when the bank no longer takes it. */
  async function using(card, part, ask) {
    try { return await ask(await access(card, part)); } catch (e) {
      if (e.ended || e.status !== 401) throw e;
      return ask(await access(card, part, true));
    }
  }

  async function balanceOf(card) {
    const link = links[card];
    const r = await using(card, 'balance', (t) => client.api('balance', 'GET', `${aisp}/accounts/${encodeURIComponent(link.account.id)}/balances`, t));
    const all = r.Data?.Balance || [];
    const b = BALANCES.map((k) => all.find((x) => x.Type === k)).find(Boolean) || all[0];
    if (!b || !/^\d+(\.\d+)?$/.test(b.Amount?.Amount || '')) throw new BankError('The test bank gave no balance');
    return { amount: `${b.CreditDebitIndicator === 'Debit' ? '-' : ''}${Number(b.Amount.Amount).toFixed(2)}`, currency: b.Amount.Currency };
  }
  async function enoughFor(card, amountMinor) {
    const link = links[card];
    if (!link.funds) return null;
    const r = await using(card, 'funds', (t) => client.api('funds check', 'POST', `${cbpii}/funds-confirmations`, t, {
      Data: { ConsentId: link.funds.consent, Reference: 'Vesopa Reader test', InstructedAmount: { Amount: pounds(amountMinor), Currency: 'GBP' } },
    }));
    const yes = r.Data?.FundsAvailableResult?.FundsAvailable ?? r.Data?.FundsAvailable;
    return typeof yes === 'boolean' ? yes : null;
  }

  /** A tap: linked or not, and what the bank says now. */
  async function check(card, amountMinor) {
    if (!Object.hasOwn(links, card)) return { linked: false };
    const { account, funds } = links[card];
    const [balance, enough] = await Promise.allSettled([balanceOf(card), enoughFor(card, amountMinor)]);
    // Ended at the bank: said so, and linked again from the start.
    if (balance.status === 'rejected' && (balance.reason.ended || [401, 403].includes(balance.reason.status))) return { linked: false, ended: true };
    if (balance.status === 'rejected') throw balance.reason;
    return { linked: true, account: account.end, balance: balance.value, enough: enough.status === 'fulfilled' ? enough.value : null, funds_check: !!funds };
  }

  function unlink(card) {
    const had = Object.hasOwn(links, card);
    delete links[card];
    if (had) save();
    return had;
  }

  return { offer, offered, start, has, finish, check, unlink };
}

module.exports = { createCards };
