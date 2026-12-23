# Vesopa Play for Alexa: set-up guide

Vesopa Play is an Alexa skill:

- **Music by touch:** the player on an Echo Show, with buttons, swipes and sliders. **Music by voice is off since 2026-12-23** (the owner's decision): Spotify's Developer Policy bars apps that let people control Spotify by voice. To put it back: `ALEXA_SPOTIFY_VOICE=1` in the back office's `.env`, and paste `vesopa_server/alexa/vesopa-play/with-spotify-voice/en-GB.json` into the console and build. Saying "Alexa, play some jazz" with no skill name still works on Spotify itself, once Spotify is linked under **Settings › Music & Podcasts** in the Alexa app.
- With music by voice on: "Alexa, ask Vesopa Screen to play some jazz", "pause", "next song", "volume up", "what's playing". It plays on the venue's **Spotify**. Alexa doesn't let a skill play Apple Music, so Apple Music stays in Vesopa Go.
- **Kitchen Display on an Echo Show:** the open kitchen orders, oldest first, with rushed ones in amber. Staff can say "Alexa, ask Vesopa Screen what's next", "how many orders are waiting" or "tell Vesopa Screen order 12 is ready" (that order is marked ready).
- **Customer Display on an Echo Show:** the customer's bill as the till rings it up, then order numbers ready for collection and the ones being made.
- **Order sounds on an Echo with no screen** (Pop, Dot): a bell for each new order.
- **Adverts on an Echo Show:** the pictures and films from the back office (**Devices › Customer display adverts**). The Customer Display plays them all the time, with their sound, above the order numbers. The Kitchen Display plays them silently, only while no order is waiting. Alexa needs `https` media, so an advert on the venue's own network (`http://192.168…`) is left out. MP4 (H.264) films are the safest choice.
- **Now playing screen on an Echo Show:** the song, the artist and the speaker, with buttons to control them.

**How live it is.** Alexa has no way to push to a screen, so an Echo asks: every 3 seconds on a Customer Display, 4 on a Kitchen Display, 10 on Now playing. An answer with nothing new draws nothing. The screen stays up until somebody closes it (`screenLock`). A TV is told over the back office's WebSocket (`cast.hello` / `cast.changed`) and changes in a fraction of a second, and so do Vesopa Go's lists (`play:changed`).

**The bill** comes from the till's customer display link (`src/display_link.js`). A till sends its bill to the back office only while a display on another computer is connected to it, so while a venue has a Customer Display on an Echo (used in the last day) or a TV, each till also lists one called **Alexa and TV screens**. No till update is needed. With several tills, choose in Vesopa Go whose bill a screen shows; otherwise it is the last one touched. The member's name is never shown.

The skill is called Vesopa Play, but people say **"Vesopa Screen"** to open it. Amazon won't build a skill with "play" in its spoken name, and an Echo Show 5 answered "open Vesopa Go" with a message about a video app (2026-12-22), so the spoken name is not "Vesopa Go" either.

The skill runs on the Vesopa back office (`https://backoffice.vesopaepos.com/alexa/vesopa-play`), not on Amazon's servers. Every request is checked as Amazon requires (its certificate, signature, timestamp and the skill ID).

## What people can say

First "Alexa, open Vesopa Screen", or put "Alexa, ask Vesopa Screen" in front. "Help" shows these on the screen.

| Say | What happens |
| --- | --- |
| "show the customer display", "show the kitchen screen" | Turns this Echo into that screen |
| "what's next", "how many orders are waiting" | Reads the kitchen orders |
| "what's in order 12" | Reads that order and says if it is ready |
| "order 12 is ready" | Marks it ready |
| "bring back order 12" | Undoes that, for 30 minutes |
| "which orders are ready" | Reads the numbers to collect |
| "pause the adverts", "resume the adverts" | Stops and starts the adverts on that screen |
| "play some jazz", "pause", "next song", "volume up", "what's playing" (only with music by voice on) | The venue's Spotify |
| "show the speakers", "move the music to the bar" (only with music by voice on) | Lists the speakers, or moves the music to one |

A Customer Display can't mark orders ready or bring them back, because customers can talk to it. They could also ask it for another screen: **Lock the customer display** (Vesopa Go, Vesopa Play › Alexa) stops that.

### "Alexa, show me the customer display", without naming the skill

A skill can't claim words of its own: Amazon offers that (name-free interaction) only to published skills with a history of use, and doesn't promise it. A person can, with a routine in the Alexa app: **More › Routines › +**, **When** › Voice › "show me the customer display", **Add action** › Customised › "ask Vesopa Screen to show the customer display", **Hear Alexa from** › the device you speak to. Vesopa Go has both phrases to copy.

### An Echo with no screen

It is for the music until it is given **Order sounds**, in Vesopa Go or by saying "Alexa, ask Vesopa Screen for order sounds". Then say "Alexa, open Vesopa Screen" to it once to start, and "Alexa, stop" to end. It plays an endless stream from the back office, silence with a bell in it (`src/play_alexa_sounds.js`), so it can't play music at the same time. Needs **Build › Interfaces › Audio Player** on.

## What people can touch

Only the staff's screens (Kitchen Display and Now playing) have controls. A Customer Display has none, because customers can reach it.

| Where | Touch | What happens |
| --- | --- | --- |
| An order | Tap | Opens it: every line, and one big **Ready** button |
| An order | Swipe right | Marks it ready. **Undo** stays at the bottom of the screen |
| An order | Press and hold | Alexa reads it out |
| The cover | Tap, tap twice, swipe left or right | Play or pause, like the song, next or previous song |
| The song line, the volume line | Tap or drag | Moves through the song, changes the volume |
| The speaker's name | Tap | Lists the speakers; tap one to move the music there |
| The adverts | Swipe | Turns to the next or previous one |
| The buttons at the bottom | Tap | Music, playlists, up next, orders, the other screens |

**Speakers:** the list is Spotify's own (Spotify Connect), so it holds Echos, Google Cast speakers, computers and phones that Spotify can see. A group made in Google Home or in the Alexa app shows as one speaker. Spotify plays to one speaker or group at a time and gives apps no way to make a group, so make groups in Google Home or the Alexa app.

## How the screens look

In Vesopa Go (1.3.10 and later: **Vesopa Play › Alexa**), the back office (**Vesopa Play**) and at play.vesopa.com/alexa. They change the same settings (`vesopa_server/src/play_alexa_settings.js`, table `epos_play_alexa_settings`):

- **Vesopa** (the Vesopa Go icon and lime) or **the venue's own** logo and colour, taken from its app, Wallet card or dine-in page. A dark colour is made lighter until it can be read.
- **Movement:** the icon draws itself when the skill opens and new orders slide in. Off means nothing moves.
- **Adverts:** play the customer display adverts on Echos too, or not.

To check a screen without an Echo, use the console's **Build › Multimodal Responses** previewer, in **Live Preview Mode**. This version of Alexa's layout language has no margins (use `spacing` or `padding`), a `Container` has no background, and a `SendEvent` inside `onDown`, `onMove` or `onUp` is dropped unless it names a `sequencer`. The tests check the first and the last.

## Personal

- The venue's name (back office branding) is on every screen and in the welcome.
- On the Kitchen Display and Now playing screens, Alexa greets a person it knows by voice: "Hello Sam". The person needs a voice ID and **Personalize skills** switched on in the Alexa app. Alexa fills in the name itself: the server doesn't see it and keeps nothing. In the console this needs **Build › Permissions › Skill Personalization**.

## Screen sizes

Everything is sized from the screen, so one layout fits the first Echo Show (1024 x 600), the Show 5, 8, 10 and 15. A round Echo gets one centred column. An Echo with an older screen version is sent a page in that version.

## What you need to do

You do steps 1 to 4 once, on your own Amazon Developer account. Claude can't create this account for you.

### 1. Create the Amazon Developer account

1. Go to developer.amazon.com and sign in with the Amazon account you want to own the skill. A company account such as support@ is best, not a personal one.
2. Accept the developer agreement. It's free.

### 2. Create the skill

1. Open developer.amazon.com/alexa/console/ask and choose **Create Skill**.
2. Name it **Vesopa Play** with primary locale **English (UK)**. Choose **Other**, then **Custom** model, then **Provision your own** hosting, then **Start from scratch**.
3. Open **Build › Interaction Model › JSON Editor**. Paste in the contents of `vesopa_server/alexa/vesopa-play/skill-package/interactionModels/custom/en-GB.json`, then choose **Save** and **Build skill**.
4. Open **Build › Endpoint**. Choose **HTTPS** and enter `https://backoffice.vesopaepos.com/alexa/vesopa-play`. For the certificate choose "My development endpoint has a certificate from a trusted certificate authority". Save.
5. Open **Build › Interfaces** and switch on **Audio Player**, and **Alexa Presentation Language** for Echo Show (Hub Landscape, Hub Round). Save, then build again.
6. Copy the **Skill ID** (it starts `amzn1.ask.skill.`).

Instead of steps 3 to 5, you can import the whole package with the ASK CLI: `ask deploy` from `vesopa_server/alexa/vesopa-play`.

### 3. Give the back office the skill ID

The back office reads it as `ALEXA_SKILL_ID` in its `.env`. Put the id in `.github/workflows/go-server.yml` (the `ALEXA_SKILL_ID` line) and run **Go - server**, live: it writes the `.env` line, restarts the back office and checks it. Until this is set, the skill endpoint refuses every request ("not set up on this server").

The back-office code with the skill has to be deployed as well (**Go - server**, live). The owner gives the word for that deploy.

### 4. Test on your own Echo

1. In the console, open **Test** and set "Skill testing is enabled in" to **Development**.
2. On an Echo signed in to the **same Amazon account**, the skill now works without being published.
3. To let other accounts test it (beta testing), open **Distribution › Availability › Beta Test** and add up to 500 email addresses.

### 5. Account linking (connect from the Alexa app)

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
3. To each Echo, say **"Alexa, open Vesopa Screen"** once. It appears in Vesopa Go straight away (cast button, or Vesopa Play › Alexa), and you choose what it shows there, on the Echo, or by voice. Amazon gives a skill no list of a person's Echos, so one that has never opened the skill can't be listed.

To disconnect, disable the skill in the Alexa app, or use **Disconnect** in Vesopa Go under Vesopa Play. Both take effect at the Echo's next request.

## Linking one Echo Show with a code

1. In Vesopa Go, open **Vesopa Play**. On an iPad the screens are in the sidebar; on a phone they're tabs. Choose **Kitchen Display** or **Customer Display**. Then tap **Link an Echo Show**.
2. Go shows a six-digit code. It works for 15 minutes.
3. On the Echo Show, say **"Alexa, open Vesopa Screen"**, then say the six numbers.
4. The Echo now shows that screen. It appears under the screen's card in Go, where **Unlink** removes it.

The "Now playing screen" card on the Vesopa Play console links an Echo Show to the now-playing screen in the same way.

## Things to know

- **Spotify on an Echo:** an Echo is a Spotify Connect speaker. If Vesopa Play says no speaker is playing, say "Alexa, Spotify Connect" to that Echo first, or choose it under **Speakers** in Vesopa Go.
- **Business use of Spotify:** see the risk already on record in `docs/OWNER-REQUESTS.md` (Spotify's Developer Policy on playing in a business).
- **Publishing to everyone (certification):** this needs 108 px and 512 px icons, privacy and terms links (set to go.vesopa.com/privacy and /terms in `skill.json`), and Amazon's review. It isn't needed for your own Echos or beta testers.

## Store pictures and film

The skill's store page (Alexa console, Distribution) has five pictures, a 33 second film and its cover, in `vesopa_server/alexa/vesopa-play/store/media`. They are drawn from the same screen files the Echo gets, with example orders, so after a change to the screens run `python make.py` in `vesopa_server/alexa/vesopa-play/store` and upload them again. `python make.py check 5 9` makes single moments of the film to look at.
