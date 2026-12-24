# Vesopa Play for Alexa: set-up guide

**One skill, Vesopa Play, does every screen** (the owner, 2026-12-23: "can we not use the skill Vesopa Play and do every job there"). It is opened with **"Alexa, open Customer Display"**, and the other screens are a word or a touch away:

| Say | Shows |
| --- | --- |
| **"Alexa, open Customer Display"** | The customer's bill, order numbers and adverts |
| then **"Alexa, kitchen display"** (or "open kitchen display") | The kitchen orders. On an Echo with no screen: order sounds |
| then **"Alexa, display music"** | The song and its buttons |
| **"Alexa, ask Customer Display to open Kitchen Display"** | The same in one go, when nothing is open on the Echo |

For the short words with nothing open, make a routine in the Alexa app: when you say "open kitchen display", a custom action, "ask customer display to open kitchen display".

**Why the other two skills got in the way.** Amazon gives a skill one spoken name, so on 2026-12-23 "Kitchen Display" and "Display Music" became skills of their own. But everything said while a skill is open goes to that skill, whichever name it uses, so an Echo that is showing one of them never reaches the next; and those two have no account linking, so each asked for a six-digit code. They still work, from the same address and the same voice model. With **Test › Skill testing is enabled in** set to **Off** for both, only Vesopa Play answers.

- **Music by touch:** the player on an Echo Show, with buttons, swipes and sliders. **Music by voice is off since 2026-12-23** (the owner's decision): Spotify's Developer Policy bars apps that let people control Spotify by voice. To put it back: `ALEXA_SPOTIFY_VOICE=1` in the back office's `.env`, and paste `vesopa_server/alexa/display-music/with-spotify-voice/en-GB.json` into the **Display Music** skill and build. Saying "Alexa, play some jazz" with no skill name still works on Spotify itself, once Spotify is linked under **Settings › Music & Podcasts** in the Alexa app.
- With music by voice on: "Alexa, ask Display Music to play some jazz", "pause", "next song", "volume up", "what's playing". It plays on the venue's **Spotify**. Alexa doesn't let a skill play Apple Music, so Apple Music stays in Vesopa Go.
- **Kitchen Display on an Echo Show:** the open kitchen orders, oldest first, with rushed ones in amber. Staff can say "Alexa, ask Kitchen Display what's next", "how many orders are waiting" or "tell Kitchen Display order 12 is ready" (that order is marked ready).
- **Customer Display on an Echo Show:** the customer's bill as the till rings it up, then order numbers ready for collection and the ones being made.
- **Order sounds on an Echo with no screen** (Pop, Dot): a bell for each new order.
- **Adverts on an Echo Show:** the pictures and films from the back office (**Devices › Customer display adverts**). The Customer Display plays them all the time, on the whole screen and with their sound. Its words are in a bar that comes up when an order is made or ready, or somebody touches the screen, and goes by itself after 8 seconds (15 for a number to collect, which is shown again each minute) while the advert plays on. A TV does the same. The Kitchen Display plays them silently, only while no order is waiting. Alexa needs `https` media, so an advert on the venue's own network (`http://192.168…`) is left out. MP4 (H.264) films are the safest choice.
- **Now playing screen on an Echo Show:** the song, the artist and the speaker, with buttons to control them.

**How live it is.** Alexa has no way to push to a screen, so an Echo asks: every 3 seconds on a Customer Display, 4 on a Kitchen Display, 10 on Now playing. An answer with nothing new draws nothing. The screen stays up until somebody closes it (`screenLock`). A TV is told over the back office's WebSocket (`cast.hello` / `cast.changed`) and changes in a fraction of a second, and so do Vesopa Go's lists (`play:changed`).

**The bill** comes from the till's customer display link (`src/display_link.js`). A till sends its bill to the back office only while a display on another computer is connected to it, so while a venue has a Customer Display on an Echo (used in the last day) or a TV, each till also lists one called **Alexa and TV screens**. No till update is needed. With several tills, choose in Vesopa Go whose bill a screen shows; otherwise it is the last one touched. The member's name is never shown.

**Opening always shows the name's screen**, whatever that Echo showed before. A screen changed on the Echo, by voice or in Vesopa Go stays until the next "Alexa, open …". Two exceptions: a Customer Display that is locked stays one, and an Echo with no screen that was given order sounds rings for them when it is opened as Customer Display.

**One Echo, up to three names.** Amazon gives the same Echo a different id in each skill and never says they are the same one, so each name is linked once on each Echo. Vesopa Go, the back office and play.vesopa.com/alexa show it as one Echo. A code made for an Echo already on the list ties the new name to it. Otherwise a new name is taken to be on the Echo of the same size that was used last, and the owner can put that right ("is on another Echo", "Same Echo as"). Unlinking takes the whole Echo off the list, or one name.

**Older Echos.** Switching a skill off and on again gives the Echo a new id, so its old line stays behind. When Amazon's own account id proves it, the old line is removed. When it is only likely, it moves to **Older Echos**, and comes back to the list if that Echo is used. The rules are in `vesopa_server/src/alexa_echos.js`.

Amazon won't build a skill with "play" in its spoken name. Until 2026-12-23 there was one skill, opened as "Vesopa Screen".

The skills run on the Vesopa back office (`https://backoffice.vesopaepos.com/alexa/vesopa-play`), not on Amazon's servers. Every request is checked as Amazon requires (its certificate, signature, timestamp and the skill ID).

## What people can say

First "Alexa, open Customer Display", or put "Alexa, ask Customer Display" in front. "Help" shows these on the screen.

| Say | What happens |
| --- | --- |
| "show the customer display", "show the kitchen screen" | Turns this Echo into that screen, until it is opened again |
| "what's next", "how many orders are waiting" | Reads the kitchen orders |
| "what's in order 12" | Reads that order and says if it is ready |
| "order 12 is ready" | Marks it ready |
| "bring back order 12" | Undoes that, for 30 minutes |
| "which orders are ready" | Reads the numbers to collect |
| "pause the adverts", "resume the adverts", "next advert" | Stops, starts and turns the adverts on that screen |
| "open Vesopa Play", "change the display" | Asks which screen, with a button for each |
| "play some jazz", "pause", "next song", "volume up", "what's playing" (only with music by voice on) | The venue's Spotify |
| "show the speakers", "move the music to the bar" (only with music by voice on) | Lists the speakers, or moves the music to one |

A Customer Display can't mark orders ready or bring them back, because customers can talk to it. They could also ask it for another screen: **Lock the customer display** (Vesopa Go, Vesopa Play, the gear, **Alexa settings**) stops that.

### An Echo with no screen

Say **"Alexa, ask Customer Display to open Kitchen Display"** (or "for order sounds") to start its order sounds, and "Alexa, stop" to end them. It plays an endless stream from the back office, silence with a bell in it (`src/play_alexa_sounds.js`), so it can't play music at the same time. Needs **Build › Interfaces › Audio Player** on in the skill. "Open Customer Display" says it needs an Echo with a screen, and "Open Display Music" that the music is chosen in Vesopa Go.

## What people can touch

The staff's screens (Kitchen Display and Now playing) have their controls on them. A Customer Display shows a few when it is touched, and hides them again: pause or play the adverts, the next one, Kitchen Display and Display Music. Customers can reach it, so it never changes an order or the music, adverts paused by touch carry on after five minutes, and **Lock the customer display** takes the other screens' buttons away.

| Where | Touch | What happens |
| --- | --- | --- |
| An order | Tap | Opens it: every line, and one big **Ready** button |
| An order | Swipe right | Marks it ready. **Undo** stays at the bottom of the screen |
| An order | Press and hold | Alexa reads it out |
| The cover | Tap, tap twice, swipe left or right | Play or pause, like the song, next or previous song |
| The song line, the volume line | Tap or drag | Moves through the song, changes the volume |
| The speaker's name | Tap | Lists the speakers; tap one to move the music there |
| The adverts, a Customer Display | Tap | Brings up the bar and its buttons |
| The adverts | Swipe | Turns to the next or previous one |
| The buttons at the bottom | Tap | Music, playlists, up next, orders, the other screens |

**Speakers:** the list is Spotify's own (Spotify Connect), so it holds Echos, Google Cast speakers, computers and phones that Spotify can see. A group made in Google Home or in the Alexa app shows as one speaker. Spotify plays to one speaker or group at a time and gives apps no way to make a group, so make groups in Google Home or the Alexa app.

## How the screens look

In Vesopa Go (**Vesopa Play**, the gear, **Alexa settings**), the back office (**Vesopa Play**) and at play.vesopa.com/alexa. They change the same settings (`vesopa_server/src/play_alexa_settings.js`, table `epos_play_alexa_settings`):

- **Vesopa** (the Vesopa Go icon and lime) or **the venue's own** logo and colour, taken from its app, Wallet card or dine-in page. A dark colour is made lighter until it can be read.
- **Movement:** the icon draws itself when the skill opens and new orders slide in. Off means nothing moves.
- **Adverts:** play the customer display adverts on Echos too, or not.

To check a screen without an Echo, use the console's **Build › Multimodal Responses** previewer, in **Live Preview Mode**. This version of Alexa's layout language has no margins (use `spacing` or `padding`), a `Container` has no background, and a `SendEvent` inside `onDown`, `onMove` or `onUp` is dropped unless it names a `sequencer`. The tests check the first and the last.

## Personal

- The venue's name (back office branding) is on every screen and in the welcome.
- On the Kitchen Display and Now playing screens, Alexa greets a person it knows by voice: "Hello Sam". The person needs a voice ID and **Personalize skills** switched on in the Alexa app. Alexa fills in the name itself: the server doesn't see it and keeps nothing. In the console this needs **Build › Permissions › Skill Personalization**, in each skill.

## Screen sizes

Everything is sized from the screen, so one layout fits the first Echo Show (1024 x 600), the Show 5, 8, 10 and 15. A round Echo gets one centred column. An Echo with an older screen version is sent a page in that version.

## What you need to do

You do steps 1 to 4 once, on your own Amazon Developer account. Claude can't create this account for you.

### 1. Create the Amazon Developer account

1. Go to developer.amazon.com and sign in with the Amazon account you want to own the skill. A company account such as support@ is best, not a personal one.
2. Accept the developer agreement. It's free.

### 2. Create the skills

Do this once for each of the three. The names and files:

| Skill | Voice model, in `vesopa_server/alexa/` |
| --- | --- |
| Vesopa Play ("customer display") | `vesopa-play/skill-package/interactionModels/custom/en-GB.json` |
| Kitchen Display ("kitchen display") | `kitchen-display/skill-package/interactionModels/custom/en-GB.json` |
| Display Music ("display music") | `display-music/skill-package/interactionModels/custom/en-GB.json` |

All are written from Vesopa Play's by `node vesopa_server/alexa/make-skills.js`: change that one, run it, and paste each into its skill. A test fails while they differ.

1. Open developer.amazon.com/alexa/console/ask and choose **Create Skill**.
2. Name it (the table above) with primary locale **English (UK)**. Choose **Other**, then **Custom** model, then **Provision your own** hosting, then **Start from scratch**.
3. Open **Build › Interaction Model › JSON Editor**. Paste in the contents of its file, then choose **Save** and **Build skill**.
4. Open **Build › Endpoint**. Choose **HTTPS** and enter `https://backoffice.vesopaepos.com/alexa/vesopa-play`. For the certificate choose "My development endpoint has a certificate from a trusted certificate authority". Save.
5. Open **Build › Interfaces** and switch on **Audio Player**, and **Alexa Presentation Language** for Echo Show (Hub Landscape, Hub Round). Save, then build again.
6. Copy the **Skill ID** (it starts `amzn1.ask.skill.`).

Instead of steps 3 to 5, you can import the whole package with the ASK CLI: `ask deploy` from its folder in `vesopa_server/alexa`.

### 3. Give the back office the skill IDs

The back office reads them as `ALEXA_SKILL_ID` in its `.env`: `id=screen`, with commas between and no spaces. The screen is `customer`, `kitchen` or `nowplaying`; an id with none is a test skill that asks what to show. The first is Vesopa Play, the one with account linking. Since 2026-12-23 only it and the test skill are there: with no skill of its own, the kitchen or the music is asked for in Vesopa Play, and a six-digit code gives the Echo the screen it was made for. Put them in `.github/workflows/go-server.yml` (the `ALEXA_SKILL_ID` line) and run **Go - server**, live: it writes the `.env` line, restarts the back office and checks it. Until this is set, the skill endpoint refuses every request ("not set up on this server").

The back-office code with the skill has to be deployed as well (**Go - server**, live). The owner gives the word for that deploy.

### 4. Test on your own Echo

1. In the console, open **Test** and set "Skill testing is enabled in" to **Development**.
2. On an Echo signed in to the **same Amazon account**, the skill now works without being published.
3. To let other accounts test it (beta testing), open **Distribution › Availability › Beta Test** and add up to 500 email addresses.

### 5. Account linking (connect from the Alexa app)

Only Vesopa Play (Customer Display) has it. Kitchen Display and Display Music are linked with a six-digit code. To give one of them account linking as well, fill in the same form in that skill, then add `:link` after its screen in `ALEXA_SKILL_ID` (`…=kitchen:link`) and run **Go - server**, live. Not before: Amazon refuses an answer that asks for linking a skill doesn't have.

This is what puts a sign-in page and **Disable skill** in the Alexa app, as Spotify has. The server's half is `vesopa_server/src/alexa_link.js`. **Go - server**, live, makes `ALEXA_LINK_CLIENT_SECRET` in the back office's `.env` once and never prints it.

In the console: **Build › Tools › Account linking**:

| Setting | Value |
| --- | --- |
| Allow users to link an account | On |
| Allow users to enable the skill without account linking | Off, so the sign-in page opens as soon as someone enables the skill |
| Grant type | Auth Code Grant |
| Web Authorization URI | `https://backoffice.vesopaepos.com/alexa/link` |
| Access Token URI | `https://backoffice.vesopaepos.com/alexa/token` |
| Client ID | `vesopa-play-alexa` |
| PKCE | On (S256). The server refuses a request without it |
| Secret | `ALEXA_LINK_CLIENT_SECRET` from the back office's `.env` |
| Authentication scheme | HTTP Basic |
| Domain list | `auth.vesopa.com` |

**The sign-in itself** is its own application in Vesopa Auth, **Alexa** (`vesopa-alexa`), with the Alexa logo and every way of signing in. `vesopa_auth/scripts/alexa-client.js` makes it once; **Go - server**, live, runs it and puts its id and secret in the back office's `.env`. Its sign-in, venue and consent pages show the Vesopa Go icon joined to Alexa's.

**From Vesopa Go and our own page** ("Allow users to link their account from within your application or website": On). **Connect Alexa** in Vesopa Go (1.3.11 and later) opens the Alexa app, which asks once and comes back, with no Vesopa sign-in and no venue to choose; without the Alexa app, Amazon's own sign-in asks. `https://play.vesopa.com/alexa` does the same from a browser. Both are `vesopa_server/src/alexa_amazon.js`. In the console, **Your Redirect URLs** needs both:

- `https://play.vesopa.com/alexa/app` (Vesopa Go)
- `https://play.vesopa.com/alexa/return` (the web page)

The skill's **Alexa Client Id** is in the code; it isn't a secret. PKCE proves each request, so the **Alexa Client Secret** isn't needed. `ALEXA_SKILL_STAGE` is `development` until the skill is published, then `live`.

Until this form is saved, an Echo says only "Account Linking Not Enabled" to an answer that carries Amazon's Link Account card, so the server leaves the card out until a first account has linked. Linking an Echo with a code works either way.

**In Vesopa Go instead of a web page** ("Authenticate using your mobile application"). Vesopa Go knows the address from 1.3.10 (`vesopa_go/lib/ui/deep_links.dart`, `pages/play_alexa.dart`); an older one lets the browser open it, which goes on to the ordinary sign-in page:

| Setting | Value |
| --- | --- |
| Your iOS App Authorization URI | `https://play.vesopa.com/alexa/app` |
| Your Android App Authorization URI | `https://play.vesopa.com/alexa/app` |

Alexa asks for no app id there: the phone checks it. Our side of that is `https://play.vesopa.com/.well-known/apple-app-site-association` (`G238FR2ZC9.com.vesopa.go`) and `/.well-known/assetlinks.json` (`com.vesopa.go` with its two SHA-256 prints), both from `vesopa_server/src/loyalty_host.js`.

On a phone without Vesopa Go, that address goes on to the ordinary sign-in page.

Codes are sent only to the **Alexa Redirect URLs** of Vesopa's own developer account (`ALEXA_VENDOR_ID`; the default is in the code).

## Connecting from the Alexa app (every Echo on one Amazon account)

1. In the Alexa app, open **More › Skills & Games › Your Skills** (**Dev** until the skill is published) and choose **Vesopa Play**.
2. Enable it, sign in with a Vesopa account, choose the venue and tap **Allow**. The person's back-office role must allow connecting the venue's music.
3. To each Echo, say **"Alexa, open Customer Display"** once. It appears in Vesopa Go straight away (under **Screens** on the Vesopa Play page, and behind its cast button), where you can change what it shows. For Kitchen Display and Display Music, use a code (below). Amazon gives a skill no list of a person's Echos, so one that has never opened the skill can't be listed.

To disconnect, disable Vesopa Play in the Alexa app, or use **Disconnect** in Vesopa Go under Vesopa Play. Both take effect at the Echo's next request.

## Linking an Echo with a code

1. In Vesopa Go, open **Vesopa Play**. Beside **Screens**, tap **Add**, then **Link an Echo with a code**, and choose **Kitchen Display**, **Customer Display** or **Now playing screen**.
2. Go shows a six-digit code. It works for 15 minutes.
3. To the Echo, say **"Alexa, open Kitchen Display"** (or **Customer Display**, or **Display Music**), then say the six numbers.
4. The Echo now shows the screen you named; the code itself is only for the venue. It appears under **Screens** with a small live picture of what it shows. **Alexa settings** (the gear) has **Rename** and **Unlink**. Each name asks for a code once on each Echo.

## Things to know

- **Spotify on an Echo:** an Echo is a Spotify Connect speaker. If Vesopa Play says no speaker is playing, say "Alexa, Spotify Connect" to that Echo first, or choose it under **Speakers** in Vesopa Go.
- **Business use of Spotify:** see the risk already on record in `docs/OWNER-REQUESTS.md` (Spotify's Developer Policy on playing in a business).
- **Publishing to everyone (certification):** this needs 108 px and 512 px icons, privacy and terms links (set to go.vesopa.com/privacy and /terms in `skill.json`), and Amazon's review. It isn't needed for your own Echos or beta testers.

## Store pictures and film

The skill's store page (Alexa console, Distribution) has five pictures, a 33 second film and its cover, in `vesopa_server/alexa/vesopa-play/store/media`. They are drawn from the same screen files the Echo gets, with example orders, so after a change to the screens run `python make.py` in `vesopa_server/alexa/vesopa-play/store` and upload them again. `python make.py check 5 9` makes single moments of the film to look at.
