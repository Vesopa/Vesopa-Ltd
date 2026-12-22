const fs = require('fs');
const path = require('path');
/**
 * A venue's own look in the browser (2026-10-11).
 *
 * Pontardawe RFC: member.pontardawerfc.com "should align with the app sign in
 * and other options". The club's own phone app is drawn in the club's colours
 * and typeface, in the device's light or dark mode, with the colour moving
 * behind the sign-in page (vesopa_loyalty/lib/data/venue_style.dart). Its
 * build gets those from PontardaweRFC/venue.json as dart-defines. The web app
 * is one build for every venue and has no defines, so the page tells it:
 * the server writes the look into the page (loyalty_app.js) and the app reads
 * it at start (lib/platform/page_venue_web.dart).
 *
 * Keep these the same as the venue's venue.json "colours". `art` is the
 * folder of the venue's own icons under public/ (see artFor). `font` is a
 * built-in family from public/assets/fonts, used when the venue has not
 * chosen fonts of its own in the back office; `website`, `phone` and `email` fill the
 * app's links the same way.
 *
 * `web: 'node'` serves the venue's members' site as server-rendered pages
 * (src/member_web.js) instead of the Flutter web build: the owner, 2026-10-11,
 * "for the web app can we use node application not the flutter one and zero
 * loading". Without it the venue keeps the Flutter build exactly as before.
 *
 * A venue not listed here looks exactly as it always did.
 */
'use strict';

const LOOKS = {
  'pontardawe-rfc': {
    club: '#8F0000', deep: '#3F0000', glow: '#C41414', font: 'montserrat',
    // The online menu (src/dinein.js menuLook): club red on a dark page over
    // the club's own lineout photograph, not The Vesopa Kitchen's lime.
    // The club's legal details and policies, for the foot of its menu (Dojo's
    // go-live checklist). The back office's own fields win when filled in.
    legal: {
      name: 'Pontardawe Rugby Football Club Limited',
      number: '10056776',
      office: 'Ynysderw Road, Pontardawe, Neath Port Talbot, SA8 4EG',
      terms: 'https://pontardawerfc.com/ordering-terms',
      privacy: 'https://pontardawerfc.com/privacy',
      refunds: 'https://pontardawerfc.com/ordering-terms#refunds',
      contact: 'https://pontardawerfc.com/contact',
    },
    menu: {
      page: '#1A0606', card: '#2A0B0B', ink: '#FFF4F2', inkSoft: '#E3C2BE',
      photo: '/assets/venues/pontardawe-rfc/menu-photo.jpg',
      logo: '/assets/venues/pontardawe-rfc/crest.png',
    },
    // The name on its cards (Wallet), unless the back office sets one.
    name: 'Pontardawe RFC',
    // The club's own website, which shares these colours and this typeface.
    // Filled in only where the back office has no link of its own.
    website: 'https://pontardawerfc.com', phone: '01792 864811', email: 'info@pontardawerfc.com',
    // The club's own phone app (owner 2026-10-12): the web app shows the
    // official store badges for these at the bottom of every page.
    ios_app: 'https://testflight.apple.com/join/cWqDESsD',
    android_app: 'https://play.google.com/store/apps/details?id=com.vesopaepos.pontardawerfc',
    web: 'node',
    // The club's crest on nothing, as its phone app's icon is: the members'
    // site's favicon, home-screen and install icons, and the logo at the top
    // of its pages, ahead of whatever the back office holds (owner,
    // 2026-10-12: "only the crest, without the background, everywhere").
    // Drawn by vesopa_loyalty/tool/make_venue_art.py into public/.
    art: '/assets/venues/pontardawe-rfc/',
    // The club's Google Wallet passes (owner, 2026-12-12: "Error adding
    // Membership card"; Google would not create the class without a logo).
    // Art from the club's crest (PontardaweRFC/brand/make_wallet_art.py).
    // Read by wallet.js applyLook and wallet_google.js buildPass.
    google: {
      classIds: { loyalty: 'com.pontardawerfc.loyalty', customer: 'com.pontardawerfc.customers' },
      // The members' card as a Generic pass laid out like the Apple poster
      // card (owner, 2026-12-17: the member's name large, Points, Tier and
      // Member No in a row, the tall match picture, each link once). Its own
      // class: members add it once and the loyalty card above is told so,
      // then expired when the new one is saved (wallet.js).
      poster: { loyalty: 'com.pontardawerfc.members' },
      logo: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/wallet-logo.png?v=1',
      hero: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/wallet-hero.png?v=1',
      wordmark: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/wallet-wordmark.png?v=1',
      // Each once (owner, 2026-12-17). Calling and the club's site are tiles
      // below, so the links are what the tiles are not.
      links: [
        { uri: 'mailto:info@pontardawerfc.com', description: 'Email the club', id: 'email' },
        { uri: 'https://vesopasoftware.com', description: 'Powered by Vesopa', id: 'vesopa' },
      ],
      // Option tiles under the card, as on Apple's Boutique card (owner,
      // 2026-12-17: all four). Google shows each (valueAddedModuleData);
      // Apple's poster card takes the ones with an `apple` action
      // (featuredActions). '@rewards' is the member's own rewards page.
      // Apple: membershipBenefits only. With viewOffersRewards and place
      // (a maps link) every iPhone logged "Received invalid pass data" on
      // each update, from the first card with them (2026-12-18); the
      // membershipBenefits link before it was taken without a warning.
      tiles: [
        { id: 'rewards', header: 'Offers and rewards', body: 'Your points and what they buy', uri: '@rewards', apple: 'membershipBenefits',
          image: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/tiles/rewards.png?v=1' },
        { id: 'directions', header: 'Directions', body: 'Ynysderw Road, Pontardawe',
          uri: 'https://maps.google.com/?q=Pontardawe+RFC,+Ynysderw+Road,+Pontardawe+SA8+4EG',
          image: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/tiles/directions.png?v=1' },
        { id: 'call', header: 'Call the club', body: '01792 864811', uri: 'tel:01792864811',
          image: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/tiles/call.png?v=1' },
        { id: 'web', header: 'Club website', body: 'Fixtures and news', uri: 'https://pontardawerfc.com',
          image: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/tiles/web.png?v=1' },
      ],
      // Google's moving shine round the QR (owner, 2026-12-17).
      shimmer: true,
      homepage: { uri: 'https://pontardawerfc.com', description: 'Pontardawe RFC' },
      // Short, so they read at a glance (owner, 2026-12-17).
      texts: [
        ['Using Your Card', 'Show the QR code at the bar, or hold your phone to the reader.'],
        ['Points', 'Earn points every visit. Your balance updates here.'],
        ['The Club', 'Ynysderw Road, Pontardawe, SA8 4EG'],
      ],
      terms: 'Issued by Pontardawe RFC. Not a payment card and has no cash value. Points follow the club\'s terms.',
      messages: [
        { id: 'welcome', header: 'Welcome to the club', body: 'Show this card at the bar to earn points.' },
      ],
      // What an old loyalty card says once the new card exists.
      newCard: {
        header: 'Your new card is ready',
        body: 'Tap Get the new card below. This card stops updating.',
        link: 'Get the new card',
      },
      loyalty: { accountNameLabel: 'Member', accountIdLabel: 'Card number', rewardsTierLabel: 'Tier', rewardsTier: 'Member' },
      callbackUrl: 'https://backoffice.vesopaepos.com/wallet/google/callback',
      // Google has retired this one and no longer calls it; set at the
      // owner's word (2026-12-17), answered by wallet.js.
      updateUrl: 'https://backoffice.vesopaepos.com/wallet/google/update',
      smartTap: true,
      // The ground, for the lock-screen card nearby (owner, 2026-12-17).
      merchantLocations: [{ latitude: 51.7163325, longitude: -3.8521699 }],
      // The Christmas offer (owner, 2026-12-18: 10% off drinks for members
      // to Christmas Eve, banner C). `live` false keeps only the slot on the
      // cards ("No offers right now"); true shows it, `notify` sends one
      // notification per card (Google addMessage, Apple changeMessage). The
      // till's discount is the Vice President scheme's, set in the back office.
      offer: {
        id: 'xmas-2026',
        // On from 2026-12-18 with its notification (owner: "then go ahead").
        live: true,
        until: '2026-12-24',
        notify: true,
        title: 'Christmas offer',
        headline: 'Merry Christmas from Pontardawe RFC \u{1F384}',
        body: 'Members get 10% off drinks at the bar until Christmas Eve. Just show your card.',
        appleMessage: 'Merry Christmas \u{1F384} %@',
      },
    },
    // The ground (owner, 2026-12-17): Apple's lock-screen card nearby.
    location: { lat: 51.7163325, lon: -3.8521699 },
    // The Hold Near Reader card on an iPhone (owner, 2026-12-22: "The
    // Lounge", option 3 with its matching fallback; the QR and Hold Near
    // Reader on one card, no contactless mark drawn on it, no button under
    // it, a message at the ground). One look day and night, for that card
    // only: the cards members already hold, and Google's, keep `card` below.
    // Art: assets/wallet/looks/pontardawe-rfc/<art>/ (artwork for iOS 27,
    // strip 375x144 pt for older iPhones). `qr` false leaves the QR out;
    // `faceId` true (owner, 2026-12-22: "encrypted card feature needed", as on
    // the PassKit card in his video) asks for Face ID to add and to tap, stops
    // sharing, and keeps the card to the holder's own Apple Account. The QR is
    // still shown without Face ID.
    nfcCard: {
      art: 'lounge',
      background: '#240609', foreground: '#FFFFFF', label: '#F0CD96',
      nearby: 'Welcome to the club. Have your card ready to earn points.',
      qr: true,
      faceId: true,
    },
    // The members' card by day and by night (owner, 2026-12-17: "choose A3
    // for night and A4 for day"): the Floodlights match drawn by
    // vesopa_loyalty/tool/card_art, black from sunset to sunrise at the
    // ground, white in daylight (src/wallet_daynight.js). Each phase's Apple
    // art is in assets/wallet/looks/pontardawe-rfc/<phase>/ (strip for older
    // iPhones, poster artwork for iOS 27), its Google art in
    // public/assets/venues/pontardawe-rfc/<phase>/. The colours are the
    // picture's own edges, so card and picture run together.
    card: {
      lat: 51.7163325, lon: -3.8521699,
      night: {
        background: '#0E0D0F', foreground: '#FFFFFF', label: '#E8A3A3',
        google: {
          logo: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-logo.png?v=1',
          hero: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-hero.png?v=1',
          banner: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-banner.png?v=1',
          poster: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-poster.png?v=3',
          howto: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-howto.png?v=2',
          offer: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-offer.png?v=1',
          wordmark: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-wordmark.png?v=1',
        },
      },
      day: {
        background: '#F5F2ED', foreground: '#3F0000', label: '#8F0000',
        google: {
          logo: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/day/wallet-logo.png?v=1',
          hero: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/day/wallet-hero.png?v=1',
          banner: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/day/wallet-banner.png?v=1',
          poster: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/day/wallet-poster.png?v=3',
          howto: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/day/wallet-howto.png?v=2',
          offer: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/day/wallet-offer.png?v=1',
          wordmark: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/day/wallet-wordmark.png?v=2',
        },
      },
    },
  },
  'loughor-rfc': {
    // Loughor RFC, the Blues (owner, 2026-11-18/19): royal blue and gold from
    // the club's own crest (LoughorRFC/brand), set like Pontardawe's.
    club: '#1238A8', deep: '#071A52', glow: '#2F62E0', font: 'montserrat',
    // The Wallet card's labels: the crest's gold.
    label: '#F5C518',
    legal: {
      name: 'Loughor RFC (1882) Limited',
      number: '13489973',
      office: 'Villa Field, Belgrave Road, Loughor, Swansea, SA4 6RF',
      terms: 'https://loughorrfc.site/ordering-terms',
      privacy: 'https://loughorrfc.site/privacy',
      refunds: 'https://loughorrfc.site/ordering-terms#refunds',
      contact: 'https://loughorrfc.site/contact',
    },
    menu: {
      page: '#060B1F', card: '#0D1533', ink: '#EEF2FF', inkSoft: '#C3CCEA',
      photo: '/assets/venues/loughor-rfc/wallet-hero.png',
      logo: '/assets/venues/loughor-rfc/crest.png',
    },
    name: 'Loughor RFC',
    website: 'https://loughorrfc.site', phone: '01792 894109', email: 'info@loughorrfc.site',
    // The apps' public tests (owner, 2026-11-19): TestFlight's public link and
    // Google Play's open testing, until they are in the stores.
    ios_app: 'https://testflight.apple.com/join/tegkU2kN',
    android_app: 'https://play.google.com/apps/testing/com.vesopaepos.loughorrfc',
    web: 'node',
    art: '/assets/venues/loughor-rfc/',
    // The club's Google Wallet passes (owner, 2026-11-19). Class ids read as
    // the club's own; links to loughorrfc.com (loughorrfc.site is only for
    // testing) and vesopaepos.com; the ground for Google Maps (club.json);
    // Smart Tap for "hold near reader"; Google's save/delete callbacks to
    // the back office (wallet.js). Read by wallet_google.js buildPass.
    google: {
      classIds: { loyalty: 'com.loughorrfc.loyalty', customer: 'com.loughorrfc.customers' },
      links: [
        { uri: 'https://loughorrfc.com', description: 'Loughor RFC', id: 'club' },
        { uri: 'https://vesopaepos.com', description: 'Vesopa EPOS', id: 'vesopa' },
      ],
      homepage: { uri: 'https://loughorrfc.com', description: 'Loughor RFC' },
      locations: [{ latitude: 51.6627, longitude: -4.0655 }],
      wordmark: 'https://backoffice.vesopaepos.com/assets/venues/loughor-rfc/wallet-wordmark.png?v=2',
      images: [{
        uri: 'https://backoffice.vesopaepos.com/assets/venues/loughor-rfc/wallet-banner.png?v=2',
        description: "Loughor RFC, Villa Field, est. 1882: members' card",
      }],
      texts: [
        ['The club', 'Loughor RFC, the Blues. Rugby at Villa Field, Belgrave Road, Loughor, since 1882.'],
        ['Using your card', 'Show the QR code at the bar, or hold your phone near the reader where the bar has one.'],
        ['Points', 'Your points balance shows on the front of the card and updates after each visit.'],
        ['Contact', '01792 894109 · info@loughorrfc.site'],
      ],
      messages: [
        { id: 'welcome', header: 'Welcome to Loughor RFC', body: 'Thanks for joining. Show this card at the bar; your points balance updates here after each visit.' },
      ],
      // As Pontardawe RFC's card: points on the face, the tier beside them.
      loyalty: { accountNameLabel: 'Member', accountIdLabel: 'Card number', rewardsTierLabel: 'Tier', rewardsTier: 'Member' },
      discoverable: { signup: 'https://member.loughorrfc.site/', signin: 'https://member.loughorrfc.site/', state: 'TRUSTED_TESTERS' },
      callbackUrl: 'https://backoffice.vesopaepos.com/wallet/google/callback',
      smartTap: true,
    },
  },
};

const HEX = /^#[0-9a-fA-F]{6}$/;

/** The venue's look, or null. */
function lookFor(slug) {
  const look = LOOKS[String(slug || '').toLowerCase()];
  if (!look || ![look.club, look.deep, look.glow].every((c) => HEX.test(c))) return null;
  return look;
}

/** The meta tag the app reads its look from, or ''. Values are fixed hex, nothing to escape. */
function pageMeta(slug) {
  const look = lookFor(slug);
  return look ? `<meta name="vesopa-look" content="${look.club},${look.deep},${look.glow}">` : '';
}

/** Whether the venue's members' site is the server-rendered one (src/member_web.js). */
function nodeWeb(slug) {
  const look = lookFor(slug);
  return !!(look && look.web === 'node');
}

/**
 * The venue's own icons, as paths on this server, or null.
 *
 * All are the crest on nothing, `apple` too: iPad Safari shows it in the tab,
 * where a white square looked wrong (owner, 2026-10-25); a home-screen
 * bookmark of the site then shows it on black. Each carries its file's date,
 * so Safari, which keeps tab icons long after a reload, fetches a new one.
 */
function artFor(slug) {
  const look = lookFor(slug);
  if (!look || !/^\/assets\/[a-z0-9/_-]+\/$/.test(look.art || '')) return null;
  const at = (file) => {
    let v = '';
    try { v = `?v=${Math.floor(fs.statSync(path.join(__dirname, '..', 'public', look.art, file)).mtimeMs / 1000).toString(36)}`; } catch { /* not on disk */ }
    return `${look.art}${file}${v}`;
  };
  return {
    crest: at('crest.png'),
    favicon: at('favicon-32.png'),
    apple: at('apple-touch-icon.png'),
    icon192: at('icon-192.png'),
    icon512: at('icon-512.png'),
    maskable512: at('maskable-512.png'),
  };
}

module.exports = { lookFor, pageMeta, nodeWeb, artFor, LOOKS };
