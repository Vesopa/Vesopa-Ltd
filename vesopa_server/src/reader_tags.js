'use strict';

/**
 * Membership cards written onto an ordinary NFC card or tag by a Vesopa Reader
 * (owner, 2026-12-25: "writing capabilities for the membership card like
 * Google Wallet and Apple Wallet ... I have a NFC card there we can write but
 * not permanently").
 *
 * A plain card cannot run Google's or Apple's Wallet protocol: those need a
 * phone that answers with cryptography. What it can hold is a short web
 * address, and that does the same job on a Vesopa Reader:
 *
 *   https://go.vesopaepos.com/mc/<22 characters>
 *
 * The 22 characters are random (128 bits) and say nothing about the member: no
 * name, no card number. This server keeps who they stand for
 * (reader_credentials.js, type `tag`), bound to the chip's own id, so
 *   - copied onto another card they are refused: that chip has another id
 *   - blocking, lost and removing work as for any linked card, at once
 *   - the card can be written again for someone else, or wiped. It is never
 *     locked: the reader does not touch a tag's lock bits or a card's keys.
 * A chip that lets its id be changed can still be copied, as any plain card
 * can: fine for points and checking in, not for money. NTAG 424 DNA
 * (reader_sun.js) is the card that cannot be copied.
 *
 * Any phone that taps the card opens that address: a page that says what the
 * card is and nothing about whose.
 */

const crypto = require('node:crypto');

const HOST = 'go.vesopaepos.com';
const TOKEN = /^[A-Za-z0-9_-]{22}$/;

const newToken = () => crypto.randomBytes(16).toString('base64url');
const urlOf = (token) => `https://${HOST}/mc/${token}`;

const PAGE = `<!doctype html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><title>Member card</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;font:17px/1.5 system-ui,sans-serif;background:#F2EFE6;color:#12160F}
main{max-width:22rem;padding:2rem;text-align:center}b{display:block;font-size:1.4rem;margin-bottom:.5rem}
i{display:block;width:3.5rem;height:.4rem;border-radius:1rem;background:#A4C614;margin:0 auto 1.5rem}
@media(prefers-color-scheme:dark){body{background:#0B0E0A;color:#F2EFE6}}</style></head>
<body><main><i></i><b>This is a member card</b>Hold it on the Vesopa Reader at the bar or the door.<br><br>Found it? Please hand it in there.</main></body></html>`;

/** GET /mc/:token: the same page for every card, real or not, so it gives nothing away. */
function memberCardPage(_req, res) {
  res.set({ 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex', 'Referrer-Policy': 'no-referrer' });
  res.type('html').send(PAGE);
}

module.exports = { newToken, urlOf, memberCardPage, TOKEN, HOST };
