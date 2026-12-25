# Vesopa Demo (Open Banking sandbox)

Static test site for https://openbankingdemo.vesopa.com, the client site of the
"Vesopa Demo" Software Statement in the Open Banking Directory Sandbox.
On the Cloud box: `/home/vesopasoftware/web/openbankingdemo.vesopa.com/public_html`.

- `/` home page (Client URI), `/logo.png` (Logo URI)
- `/callback` where a test bank sends the customer back (Redirect URI). It only
  shows how it went; exchanging the code for a payment needs a server part.

Redirect and client addresses are permanent on a Software Statement, so never
move `/callback`, `/` or `/logo.png`. No keys or certificates belong here.
openbanking.vesopa.com is kept for live and is untouched.
