# Vesopa Demo (Open Banking sandbox)

https://openbankingdemo.vesopa.com: one £1.00 pay by bank test payment at Open
Banking's Model Bank (Ozone, Read/Write API v4.0). Test money only. A Node app
with no packages.

| Address | What |
| --- | --- |
| `/` | the button (Client URI); `/logo.png` is the Logo URI |
| `POST /pay` | asks the bank for a consent and sends the customer there |
| `/callback` | where the bank sends them back (Redirect URI) |
| `POST /finish` | checks the bank's signed answer, then makes the payment, or goes on linking a card |
| `/link/<code>`, `POST /link` | links a card tapped on a Vesopa Reader to a test account |
| `POST /api/cards/check`, `/link`, `/unlink` | for the Vesopa back office only |

`/`, `/logo.png` and `/callback` are permanent on the Software Statement: never
move them. openbanking.vesopa.com is kept for live and is untouched.

- `client.js` is the way to the bank, `bank.js` the payment, `cards.js` the card check, `server.js` the site. `npm test` runs the
  whole payment against a pretend bank.
- An approval works once, for 30 minutes, with the browser that started it.
  At most 40 tests an hour. Payments waiting are kept in memory, so a restart
  forgets them.

## On the server

`/home/vesopasoftware/web/openbankingdemo.vesopa.com/private/`: `nodeapp/` (this
folder, with the `ecosystem.config.cjs` made there) and `ob/` (config.json and
the sandbox keys, readable by the account only, never in git). Port 20013, pm2
name `openbankingdemo.vesopa.com`, the panel's NodeJS proxy template.

To update: copy `server.js`, `bank.js`, `package.json` and `public/` there, then,
as `vesopasoftware`, `pm2 restart openbankingdemo.vesopa.com`. Name it every
time. Do not use the panel's `v-add-nodejs-app` here: it restarts every app of
the account, the back office and the tills with it.

## Card check for the Vesopa Reader

Back office, Devices > Vesopa Readers > **Check a card (test)** (`vesopa_server/src/reader_card_check.js`).
A card is linked once to a test account, with two approvals at the test bank: the balance
(AISP) and "is there enough?" (CBPII). Every tap then asks the bank live. The back office
sends a code for the card, never what is on it.

- A Software Statement of its own, "Vesopa Demo Cards": `cards` in config.json holds its
  `client_id` and `software_id`. Without `cards` this part is off.
- `api_key` in config.json is `OPENBANKING_DEMO_KEY` in the back office's `.env`.
- `ob/cards.json`: the linked cards and the bank's tokens for test accounts. Delete it to unlink all.
