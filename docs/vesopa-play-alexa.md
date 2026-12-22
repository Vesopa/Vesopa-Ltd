# Vesopa Play for Alexa: set-up guide

Vesopa Play is an Alexa skill that does four things:

- **Music by voice:** "Alexa, ask Vesopa Screen to play some jazz", "pause", "next song", "volume up", "what's playing". It plays on the venue's **Spotify**. Alexa doesn't let a skill play Apple Music, so Apple Music stays in Vesopa Go.
- **Kitchen Display on an Echo Show:** the open kitchen orders, oldest first, with rushed ones in amber. Staff can say "Alexa, ask Vesopa Screen what's next", "how many orders are waiting" or "tell Vesopa Screen order 12 is ready" (that order is marked ready).
- **Customer Display on an Echo Show:** order numbers ready for collection, and the ones being made.
- **Adverts on an Echo Show:** the pictures and films from the back office (**Devices › Customer display adverts**). The Customer Display plays them all the time, with their sound, above the order numbers. The Kitchen Display plays them silently, only while no order is waiting. Alexa needs `https` media, so an advert on the venue's own network (`http://192.168…`) is left out. MP4 (H.264) films are the safest choice.
- **Now playing screen on an Echo Show:** the song, the artist and the speaker.

The screens ask for fresh orders every 20 seconds and stay up for 10 minutes after anyone last spoke to the Echo. After that, say "Alexa, open Vesopa Screen" to bring the screen back.

The skill is called Vesopa Play, but people say **"Vesopa Screen"** to open it. Amazon won't build a skill with "play" in its spoken name, and an Echo Show 5 answered "open Vesopa Go" with a message about a video app (2026-12-22), so the spoken name is not "Vesopa Go" either.

The skill runs on the Vesopa back office (`https://backoffice.vesopaepos.com/alexa/vesopa-play`), not on Amazon's servers. Every request is checked as Amazon requires (its certificate, signature, timestamp and the skill ID).

## What people can say

First "Alexa, open Vesopa Screen", or put "Alexa, ask Vesopa Screen" in front. "Help" shows these on the screen.

| Say | What happens |
| --- | --- |
| "what's next", "how many orders are waiting" | Reads the kitchen orders |
| "what's in order 12" | Reads that order and says if it is ready |
| "order 12 is ready" | Marks it ready |
| "bring back order 12" | Undoes that, for 30 minutes |
| "which orders are ready" | Reads the numbers to collect |
| "pause the adverts", "resume the adverts" | Stops and starts the adverts on that screen |
| "play some jazz", "pause", "next song", "volume up", "what's playing" | The venue's Spotify |

A Customer Display can't mark orders ready or bring them back, because customers can talk to it.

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
5. Open **Build › Interfaces** and switch on **Alexa Presentation Language** for Echo Show (Hub Landscape, Hub Round). Save, then build again.
6. Copy the **Skill ID** (it starts `amzn1.ask.skill.`).

Instead of steps 3 to 5, you can import the whole package with the ASK CLI: `ask deploy` from `vesopa_server/alexa/vesopa-play`.

### 3. Give the back office the skill ID

The back office reads it as `ALEXA_SKILL_ID` in its `.env`. Put the id in `.github/workflows/go-server.yml` (the `ALEXA_SKILL_ID` line) and run **Go - server**, live: it writes the `.env` line, restarts the back office and checks it. Until this is set, the skill endpoint refuses every request ("not set up on this server").

The back-office code with the skill has to be deployed as well (**Go - server**, live). The owner gives the word for that deploy.

### 4. Test on your own Echo

1. In the console, open **Test** and set "Skill testing is enabled in" to **Development**.
2. On an Echo signed in to the **same Amazon account**, the skill now works without being published.
3. To let other accounts test it (beta testing), open **Distribution › Availability › Beta Test** and add up to 500 email addresses.

## Linking an Echo Show to the venue (staff, every Echo)

1. In Vesopa Go, open **Vesopa Play**. On an iPad the screens are in the sidebar; on a phone they're tabs. Choose **Kitchen Display** or **Customer Display**. Then tap **Link an Echo Show**.
2. Go shows a six-digit code. It works for 15 minutes.
3. On the Echo Show, say **"Alexa, open Vesopa Screen"**, then say the six numbers.
4. The Echo now shows that screen. It appears under the screen's card in Go, where **Unlink** removes it.

The "Now playing screen" card on the Vesopa Play console links an Echo Show to the now-playing screen in the same way.

## Things to know

- **Spotify on an Echo:** an Echo is a Spotify Connect speaker. If Vesopa Play says no speaker is playing, say "Alexa, Spotify Connect" to that Echo first, or choose it under **Speakers** in Vesopa Go.
- **Business use of Spotify:** see the risk already on record in `docs/OWNER-REQUESTS.md` (Spotify's Developer Policy on playing in a business).
- **Publishing to everyone (certification):** this needs 108 px and 512 px icons, privacy and terms links (set to go.vesopa.com/privacy and /terms in `skill.json`), and Amazon's review. It isn't needed for your own Echos or beta testers.
