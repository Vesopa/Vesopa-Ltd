# "Your Vesopa account works — it has just not been given access"

Seen at auth.vesopa.com when somebody signs in to the back office, till,
kitchen screen, customer display or kiosk. **Their account is fine.** These
applications do not let people join on their own (`allow_self_enroll = 0`), so
somebody has to add the account to them once. Making the venue in
admin.vesopa.com with their email does **not** do this by itself.

First case: Alltwen RFC (venue 101), dylanking17@googlemail.com, 2026-12-09.

## Copy the address from their screen

The page shows "Signed in as …". Use that address exactly. If it is not the
address the venue was set up with, they are signed in with the wrong account:
tell them to press **Use a different account**.

## Fix it: pick one

### A. GitHub, one run (the venue's owner or manager, all five apps)

1. GitHub > Vesopa/Vesopa-Ltd > **Actions** > **Back office - patch** > **Run workflow**.
2. target **live**, files **empty**, run **grant-venue-apps**,
   email **the address from their screen**, confirm **deploy**.
3. The run's summary lists each app: `let in`, `already in` or `restored`.
   It gives `backoffice.admin` and `till.manager`.

It never creates an account (an unknown address is refused, nothing changed),
only adds, sends no email, and does not touch or restart the back office.

### B. auth.vesopa.com (any person, chosen app and role)

auth.vesopa.com/developers > the application (e.g. Vesopa Back Office) >
**People** > **Invite**: email and role. They get an email and accept with
one tap, or are let in the next time they sign in with that address.

### C. The back office (the venue's own manager, for their staff)

Back office > Users > **Invite through Vesopa** next to the person. Once a
venue's manager is in (A or B), they add their own staff this way and Vesopa
does not have to be involved.

## Then

They press **Back to Vesopa Back Office** (or open the app again) and sign
in. No new password, nothing to install.

## Still turned away?

* "suspended" on the page: someone paused them. Restore them in B (People).
* Wrong address: they signed in with another Google account. Use a different account.
* The run says "has no Vesopa account": they have never signed in. Ask them to
  sign in once at auth.vesopa.com with that address, then run A again.
