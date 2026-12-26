# Vesopa Demo (Open Banking sandbox)

https://openbankingdemo.vesopa.com: one £1.00 pay by bank test payment at Open
Banking's Model Bank (Ozone, Read/Write API v4.0). Test money only. A Node app
with no packages.

| Address | What |
| --- | --- |
| `/` | the button (Client URI); `/logo.png` is the Logo URI |
| `POST /pay` | asks the bank for a consent and sends the customer there |
| `/callback` | where the bank sends them back (Redirect URI) |
| `POST /finish` | checks the bank's signed answer, then makes the payment |
| `/p/<code>` | a payment a till asked for: the page a Vesopa Reader opens |
| `/api/requests` | for the Vesopa back office only (`api_key` in config.json, `OPENBANKING_DEMO_KEY` there): ask for an amount, how it stands, cancel |

`/`, `/logo.png` and `/callback` are permanent on the Software Statement: never
move them. openbanking.vesopa.com is kept for live and is untouched.

- `bank.js` talks to the bank, `server.js` is the site. `npm test` runs the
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
