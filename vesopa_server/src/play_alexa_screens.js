/**
 * The Echo Show screens (APL) for Vesopa Play: kitchen, customer, now playing,
 * and the page of instructions (linking and help).
 *
 * Sizes are in vh/vw so the same page fits the first Echo Show (1024 x 600),
 * the Show 5 (960 x 480), the Show 8 and 10 (1280 x 800) and the Show 15. A
 * round Echo gets one centred column. Words come from the data source: APL
 * gives a parameter named `payload` the whole of `datasources`, so what is
 * read here as payload.screen is sent as { screen }.
 *
 * screen.look (src/play_alexa_settings.js) is the venue's choice: its colour,
 * its logo or the Vesopa Go icon, and whether anything moves. What moves is
 * drawn in its finished place and animated from elsewhere, so a screen whose
 * animation never runs is still complete:
 *   - opening the skill: the Go icon's ring appears, its dot runs round it and
 *     the V rises, then the screen comes up underneath;
 *   - an order that was not on the screen before slides in; a number newly
 *     ready to collect grows into place;
 *   - bars move, and the song's line fills, while music plays;
 *   - whatever is pressed gives under the finger.
 *
 * Touch (owner, 2026-12-22: "all the touch possible options, gesture possible
 * options"). Everything sent back is a UserEvent that play_alexa.js answers.
 *   the customer's screen, or any advert     tap: the bar and its buttons
 *   an order     tap: open it; swipe right: ready; hold: Alexa reads it out
 *   the cover    tap: play or pause; swipe left: next song; double tap: like
 *   the heart    like
 *   the song and volume lines: drag, or touch where it should be
 *   speakers, playlists, what is next: tap one
 */
'use strict';

const crypto = require('crypto');

const GROUND = '#111111';
const CARD = '#20201D';
const PER_PAGE = 6; // orders on one page
const LIME = '#C6E24A';
const AMBER = '#F5B301';
const WHITE = '#F5F5F0';
const GREY = '#B8B8AE';
const NEWEST = '2023.3';
const REFRESH_FOR_MS = 24 * 3600000;
const ROUND = '${viewport.shape == \'round\'}';
const WIDE = '${viewport.shape != \'round\'}';

/** An older Echo is sent the newest version it says it can draw. */
function aplVersion(max) {
  const m = /^(\d{1,4})\.(\d{1,2})$/.exec(String(max || ''));
  if (!m) return NEWEST;
  const [y, n] = NEWEST.split('.').map(Number);
  return Number(m[1]) < y || (Number(m[1]) === y && Number(m[2]) < n) ? m[0] : NEWEST;
}

// The Vesopa Go icon, drawn (vesopa_go/store/icon-1024.png): ring, dot, V.
const GRAPHICS = {
  ring: { type: 'AVG', version: '1.0', width: 1024, height: 1024, items: [{ type: 'path', pathData: 'M649 253.5A293 293 0 1 0 796 440', stroke: '#FFFFFF', strokeWidth: 30, strokeLineCap: 'round', fill: 'transparent' }] },
  dot: { type: 'AVG', version: '1.0', width: 1024, height: 1024, items: [{ type: 'path', pathData: 'M620.5 253a29 29 0 1 0 58 0a29 29 0 1 0 -58 0Z', fill: '#A5C715' }] },
  vee: {
    type: 'AVG', version: '1.0', width: 1024, height: 1024,
    items: [
      { type: 'path', pathData: 'M222 314L352 314L588 744L457 744Z', fill: '#A5C715' },
      { type: 'path', pathData: 'M580 529L709 529L592 744L461 744Z', fill: '#FFFFFF' },
      { type: 'path', pathData: 'M696 314L825 314L709 529L580 529Z', fill: '#A5C715' },
    ],
  },
};
/** Every button's picture, on a 24 x 24 grid (most are Google's Material icons, Apache 2.0). */
const KEYS = {
  quieter: 'M4 9L4 15L8 15L13 20L13 4L8 9ZM16 11L22 11L22 13L16 13Z',
  previous: 'M6 6L8 6L8 18L6 18ZM19 6L19 18L9.5 12Z',
  play: 'M8 5L19 12L8 19Z',
  pause: 'M6 5L10 5L10 19L6 19ZM14 5L18 5L18 19L14 19Z',
  next: 'M5 6L14.5 12L5 18ZM16 6L18 6L18 18L16 18Z',
  louder: 'M4 9L4 15L8 15L13 20L13 4L8 9ZM16 11L18 11L18 9L20 9L20 11L22 11L22 13L20 13L20 15L18 15L18 13L16 13Z',
  volume: 'M3 9L3 15L7 15L12 20L12 4L7 9ZM16.5 12C16.5 10.23 15.48 8.71 14 7.97L14 16.02C15.48 15.29 16.5 13.77 16.5 12ZM14 3.23L14 5.29C16.89 6.15 19 8.83 19 12C19 15.17 16.89 17.85 14 18.71L14 20.77C18.01 19.86 21 16.28 21 12C21 7.72 18.01 4.14 14 3.23Z',
  like: 'M12 21.35L10.55 20.03C5.4 15.36 2 12.28 2 8.5C2 5.42 4.42 3 7.5 3C9.24 3 10.91 3.81 12 5.09C13.09 3.81 14.76 3 16.5 3C19.58 3 22 5.42 22 8.5C22 12.28 18.6 15.36 13.45 20.04Z',
  music: 'M12 3L12 13.55C11.41 13.21 10.73 13 10 13C7.79 13 6 14.79 6 17C6 19.21 7.79 21 10 21C12.21 21 14 19.21 14 17L14 7L18 7L18 3Z',
  playlists: 'M20 2L8 2C6.9 2 6 2.9 6 4L6 16C6 17.1 6.9 18 8 18L20 18C21.1 18 22 17.1 22 16L22 4C22 2.9 21.1 2 20 2ZM18 7L15 7L15 12.5C15 13.88 13.88 15 12.5 15C11.12 15 10 13.88 10 12.5C10 11.12 11.12 10 12.5 10C13.07 10 13.58 10.19 14 10.51L14 5L18 5ZM4 6L2 6L2 20C2 21.1 2.9 22 4 22L18 22L18 20L4 20Z',
  queue: 'M15 6L3 6L3 8L15 8ZM15 10L3 10L3 12L15 12ZM3 16L11 16L11 14L3 14ZM17 6L17 14.18C16.69 14.07 16.35 14 16 14C14.34 14 13 15.34 13 17C13 18.66 14.34 20 16 20C17.66 20 19 18.66 19 17L19 8L22 8L22 6Z',
  orders: 'M11 9L9 9L9 2L7 2L7 9L5 9L5 2L3 2L3 9C3 11.12 4.66 12.84 6.75 12.97L6.75 22L9.25 22L9.25 12.97C11.34 12.84 13 11.12 13 9L13 2L11 2ZM16 6L16 14L18.5 14L18.5 22L21 22L21 2C18.24 2 16 4.24 16 6Z',
  customers: 'M16 11C17.66 11 18.99 9.66 18.99 8C18.99 6.34 17.66 5 16 5C14.34 5 13 6.34 13 8C13 9.66 14.34 11 16 11ZM8 11C9.66 11 10.99 9.66 10.99 8C10.99 6.34 9.66 5 8 5C6.34 5 5 6.34 5 8C5 9.66 6.34 11 8 11ZM8 13C5.67 13 1 14.17 1 16.5L1 19L15 19L15 16.5C15 14.17 10.33 13 8 13ZM16 13C15.71 13 15.38 13.02 15.03 13.05C16.19 13.89 17 15.02 17 16.5L17 19L23 19L23 16.5C23 14.17 18.33 13 16 13Z',
  screens: 'M21 3L3 3C1.9 3 1 3.9 1 5L1 17C1 18.1 1.9 19 3 19L8 19L8 21L16 21L16 19L21 19C22.1 19 23 18.1 23 17L23 5C23 3.9 22.1 3 21 3ZM21 17L3 17L3 5L21 5Z',
  back: 'M20 11L7.83 11L13.42 5.41L12 4L4 12L12 20L13.41 18.59L7.83 13L20 13Z',
  undo: 'M12.5 8C9.85 8 7.45 8.99 5.6 10.6L2 7L2 16L11 16L7.38 12.38C8.77 11.22 10.54 10.5 12.5 10.5C16.04 10.5 19.05 12.81 20.1 16L22.47 15.22C21.08 11.03 17.15 8 12.5 8Z',
  speaker: 'M17 2L7 2C5.9 2 5 2.9 5 4L5 20C5 21.1 5.9 22 7 22L17 22C18.1 22 19 21.1 19 20L19 4C19 2.9 18.1 2 17 2ZM12 4C13.1 4 14 4.9 14 6C14 7.1 13.1 8 12 8C10.9 8 10 7.1 10 6C10 4.9 10.9 4 12 4ZM12 20C9.24 20 7 17.76 7 15C7 12.24 9.24 10 12 10C14.76 10 17 12.24 17 15C17 17.76 14.76 20 12 20ZM12 12C10.34 12 9 13.34 9 15C9 16.66 10.34 18 12 18C13.66 18 15 16.66 15 15C15 13.34 13.66 12 12 12Z',
  speakers: 'M18.2 1L9.8 1C8.81 1 8 1.81 8 2.8L8 17.2C8 18.19 8.81 19 9.8 19L18.2 19C19.19 19 20 18.19 20 17.2L20 2.8C20 1.81 19.19 1 18.2 1ZM14 3C15.1 3 16 3.89 16 5C16 6.11 15.1 7 14 7C12.9 7 12 6.11 12 5C12 3.89 12.9 3 14 3ZM14 16.5C11.79 16.5 10 14.71 10 12.5C10 10.29 11.79 8.5 14 8.5C16.21 8.5 18 10.29 18 12.5C18 14.71 16.21 16.5 14 16.5ZM6 5L4 5L4 21C4 22.1 4.89 23 6 23L16 23L16 21L6 21Z',
  computer: 'M20 18C21.1 18 22 17.1 22 16L22 6C22 4.9 21.1 4 20 4L4 4C2.9 4 2 4.9 2 6L2 16C2 17.1 2.9 18 4 18L0 18L0 20L24 20L24 18ZM4 6L20 6L20 16L4 16Z',
  phone: 'M17 1L7 1C5.9 1 5 1.9 5 3L5 21C5 22.1 5.9 23 7 23L17 23C18.1 23 19 22.1 19 21L19 3C19 1.9 18.1 1 17 1ZM17 19L7 19L7 5L17 5Z',
};
for (const [name, pathData] of Object.entries(KEYS)) {
  GRAPHICS[name] = { type: 'AVG', version: '1.0', width: 24, height: 24, parameters: [{ name: 'ink', type: 'color', default: WHITE }], items: [{ type: 'path', pathData, fill: '${ink}' }] };
}
const KEY_NAMES = { quieter: 'Quieter', previous: 'Back one song', play: 'Play', pause: 'Pause', next: 'Next song', louder: 'Louder', like: 'Add to Liked Songs' };
/** A picture on a button. The word it stands for is the button's accessibilityLabel. */
const icon = (name, size, ink, extra = {}) => ({ type: 'VectorGraphic', source: name, ink, width: size, height: size, scale: 'best-fit', ...extra });

/** One animation; `hold` is the part of it spent waiting, so no flash first. */
const animate = (ms, value, { hold = 0, ...extra } = {}) => ({
  type: 'AnimateItem', duration: Math.round(ms / (1 - hold)), easing: hold ? `path(${hold},0,${(hold + (1 - hold) * 0.3).toFixed(3)},0.85)` : 'path(0.2,0.8,0.2,1)', value, ...extra,
});
const fade = (from, to) => ({ property: 'opacity', from, to });
const move = (from, to) => ({ property: 'transform', from: [from], to: [to] });
/** Slides up into place, after `wait` ms. */
const arrive = (wait = 0) => ({ onMount: [animate(420, [fade(0, 1), move({ translateY: '7vh' }, { translateY: 0 })], { hold: wait ? wait / (wait + 420) : 0 })] });
const pop = (wait = 0) => ({ onMount: [animate(520, [fade(0, 1), move({ scale: 0.6 }, { scale: 1 })], { hold: wait ? wait / (wait + 520) : 0 })] });
const OPENING_MS = 2100;

/** The Go icon, whole. */
const mark = (size, extra = {}) => ({
  type: 'Container', width: size, height: size, ...extra,
  items: ['ring', 'vee', 'dot'].map((g) => ({ type: 'VectorGraphic', source: g, width: '100%', height: '100%', scale: 'best-fit', position: 'absolute' })),
});
/** ... and drawing itself over the whole screen, then gone. */
const opening = () => ({
  type: 'Frame', position: 'absolute', width: '100vw', height: '100vh', backgroundColor: GROUND, opacity: 0,
  onMount: [animate(420, [fade(1, 0)], { hold: 0.8 })],
  items: [{
    type: 'Container', width: '100vw', height: '100vh', alignItems: 'center', justifyContent: 'center',
    items: [{
      type: 'Container', width: '64vh', height: '64vh',
      items: [
        { type: 'VectorGraphic', source: 'ring', width: '100%', height: '100%', scale: 'best-fit', position: 'absolute', onMount: [animate(900, [fade(0, 1), move({ rotate: -160 }, { rotate: 0 })])] },
        { type: 'VectorGraphic', source: 'vee', width: '100%', height: '100%', scale: 'best-fit', position: 'absolute', onMount: [animate(560, [fade(0, 1), move({ translateY: '9vh' }, { translateY: 0 })], { hold: 0.3 })] },
        { type: 'VectorGraphic', source: 'dot', width: '100%', height: '100%', scale: 'best-fit', position: 'absolute', onMount: [animate(1300, [move({ rotate: -360 }, { rotate: 0 })])] },
      ],
    }],
  }],
});
/** Four bars that move while music plays. */
const bars = (look) => ({
  type: 'Container', direction: 'row', height: '5vh', width: '7vh', alignItems: 'end', spacing: '1.2vw',
  items: [0.55, 1, 0.7, 0.4].map((h, i) => ({
    type: 'Frame', width: '1vh', height: `${(4.6 * h).toFixed(1)}vh`, spacing: '0.6vh', borderRadius: '0.5vh', backgroundColor: look.accent,
    ...(look.motion ? { onMount: [{ type: 'AnimateItem', sequencer: `bar${i}`, duration: 380 + i * 90, repeatCount: 1500, repeatMode: 'reverse', easing: 'ease-in-out', value: [{ property: 'transform', from: [{ scaleY: 1 }], to: [{ scaleY: 0.35 + (i % 2) * 0.2 }] }] }] } : {}),
  })),
});

/** Something to touch: `send` goes to the server, and it gives when pressed. */
const touchable = (send, extra = {}) => ({
  type: 'TouchWrapper',
  ...(send ? { onPress: [{ type: 'SendEvent', arguments: send }] } : {}),
  onDown: [{ type: 'SetValue', property: 'transform', value: [{ scale: 0.95 }] }],
  onUp: [{ type: 'SetValue', property: 'transform', value: [{ scale: 1 }] }],
  onCancel: [{ type: 'SetValue', property: 'transform', value: [{ scale: 1 }] }],
  ...extra,
});
const filled = (items, extra = {}) => ({ type: 'Container', width: '100%', height: '100%', justifyContent: 'center', items, ...extra });
const swipe = (direction, send, items = []) => ({ type: 'SwipeAway', direction, action: 'slide', items, onSwipeDone: [{ type: 'SendEvent', arguments: send }] });

/** A line to drag along; `perSecond` fills it by itself while a song plays. */
function slider(id, at, send, look, { perSecond = 0, label } = {}) {
  const here = '${Math.max(0, Math.min(1, event.component.x / event.component.width))}';
  const set = (property, value) => ({ type: 'SetValue', componentId: id, property, value });
  return {
    type: 'TouchWrapper', id, width: '100%', height: '9vh', accessibilityLabel: label,
    bind: [{ name: 'at', type: 'number', value: Number(at.toFixed(4)) }, { name: 'held', type: 'boolean', value: false }],
    onDown: [set('held', true), set('at', here)],
    onMove: [set('at', here)],
    // Commands under a finger run in APL's fast mode, which drops a SendEvent
    // unless it has a sequencer of its own.
    onUp: [set('held', false), set('at', here), { type: 'SendEvent', sequencer: 'slider', arguments: [...send, here] }],
    onCancel: [set('held', false)],
    ...(perSecond ? { handleTick: [{ minimumDelay: 1000, when: '${!held}', commands: [set('at', `\${Math.min(1, at + ${perSecond.toFixed(6)})}`)] }] } : {}),
    items: [filled([{
      type: 'Frame', width: '100%', height: '${held ? \'2.6vh\' : \'1.4vh\'}', borderRadius: '1.3vh', backgroundColor: '#3A3A35',
      items: [{ type: 'Frame', width: '${at * 100}%', height: '100%', borderRadius: '1.3vh', backgroundColor: look.accent }],
    }])],
  };
}

const text = (value, size, color, extra = {}) => ({ type: 'Text', text: value, fontSize: size, color, maxLines: 1, ...extra });
const bold = { fontWeight: '800' };

/** How big each kitchen card is, so one order fills the screen and six fit. */
function cardSize(n) {
  if (n <= 1) return { w: '92vw', h: '72vh', number: '13vh', where: '7vh', item: '7vh', lines: 5 };
  if (n === 2) return { w: '46vw', h: '72vh', number: '10vh', where: '5vh', item: '5.4vh', lines: 7 };
  if (n === 3) return { w: '30.6vw', h: '72vh', number: '8vh', where: '4.4vh', item: '5vh', lines: 8 };
  return { w: '30.6vw', h: '36vh', number: '6.4vh', where: '3.8vh', item: '4vh', lines: 4 };
}

const header = (screen, look) => ({
  type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '10vh', alignItems: 'center',
  items: [
    ...(look.own ? [] : [mark('9vh')]),
    ...(screen.playing ? [bars(look)] : []),
    // The moving bars say "now playing"; words only when there is more to say.
    text(screen.playing && screen.title === 'Now playing' ? '' : '${payload.screen.title}', '5vh', look.accent, { fontWeight: '700', grow: 1, shrink: 1, spacing: look.own && !screen.playing ? 0 : '1.2vw' }),
    look.logo
      ? { type: 'Image', source: '${payload.screen.look.logo}', width: '30vw', height: '9vh', scale: 'best-fit', align: 'right', accessibilityLabel: '${payload.screen.venue}' }
      : text('${payload.screen.venue}', '4vh', GREY, { textAlign: 'right', maxWidth: '40vw' }),
  ],
});
/**
 * Where else this Echo can go: [{ label, icon, text, send, main }], staff
 * screens only. A picture, with `text` beside it only when a picture cannot say
 * it (which order Undo brings back); a button with no picture is its label.
 */
const round = (label, picture, colour, vh, extra) => ({
  width: `${vh}vh`, height: `${vh}vh`, spacing: '1.2vw', accessibilityLabel: label, ...extra,
  items: [{
    type: 'Frame', width: '100%', height: '100%', borderRadius: `${vh / 2}vh`, backgroundColor: colour,
    items: [filled(picture, { alignItems: 'center' })],
  }],
});
const pill = (n, look) => (n.icon && !n.text ? touchable(n.send, round(n.label, [icon(n.icon, '5.6vh', n.main ? GROUND : WHITE)], n.main ? look.accent : CARD, 10)) : touchable(n.send, {
  height: '10vh', spacing: '1.2vw', accessibilityLabel: n.label,
  items: [{
    type: 'Frame', height: '100%', borderRadius: '5vh', backgroundColor: n.main ? look.accent : CARD,
    items: [{
      type: 'Container', direction: 'row', height: '100%', alignItems: 'center', paddingLeft: '2.6vh', paddingRight: '3vh',
      items: [...(n.icon ? [icon(n.icon, '5vh', n.main ? GROUND : WHITE)] : []), text(n.text || n.label, '4vh', n.main ? GROUND : WHITE, { fontWeight: '700', spacing: '1.2vh' })],
    }],
  }],
}));

/**
 * The bar along the foot of a screen that is for looking at: the adverts, and
 * the customer's (owner, 2026-12-23: "show for a while and vanish automatically
 * without the adverts being stopped"). It lies over the picture, comes up when
 * there is something to say or the screen is touched, and fades by itself. It
 * has a sequencer of its own, so nothing else on the screen stops for it.
 */
const BAR_MS = 8000;
const showBar = (ms = BAR_MS) => {
  const set = (value) => ({ type: 'SetValue', componentId: 'bar', property: 'display', value });
  const to = (opacity, duration) => ({ type: 'AnimateItem', componentId: 'bar', duration, value: [{ property: 'opacity', to: opacity }] });
  // Out of the way as well as unseen: a hidden button must not be pressed.
  return { type: 'Sequential', sequencer: 'bar', commands: [set('normal'), to(1, 300), { type: 'Idle', delay: ms }, to(0, 600), set('invisible')] };
};
/** `buttons`: [{ label, icon, send }], or `press` (commands) and `picture` for one that works on the Echo itself. */
const bar = ({ words = [], buttons = [], up = false }) => ({
  type: 'Frame', id: 'bar', position: 'absolute', bottom: 0, left: 0, width: '100vw', backgroundColor: '#111111E6',
  height: `\${viewport.shape == 'round' ? '46vh' : '26vh'}`, opacity: up ? 1 : 0, display: up ? 'normal' : 'invisible',
  items: [{
    type: 'Container', width: '100%', height: '100%', paddingLeft: '4vw', paddingRight: '4vw', alignItems: 'center',
    direction: `\${viewport.shape == 'round' ? 'column' : 'row'}`,
    items: [
      { type: 'Container', grow: `\${viewport.shape == 'round' ? 0 : 1}`, shrink: 1, paddingTop: `\${viewport.shape == 'round' ? '2vh' : 0}`, items: words },
      {
        type: 'Container', direction: 'row', paddingTop: `\${viewport.shape == 'round' ? '1vh' : 0}`,
        items: buttons.map((b) => touchable(b.send, round(b.label, b.picture || [icon(b.icon, '8vh', WHITE)], '#3A3A35', 15, b.press ? { onPress: b.press } : {}))),
      },
    ],
  }],
});
/**
 * Spotify's full logo, white on our near-black, never under 70 dp wide and with
 * room round it, wherever its songs and playlists are shown (its design
 * guidelines; public/play-assets/README.md).
 */
const spotify = (screen, extra = {}) => (screen.brand
  ? [{ type: 'Image', source: '${payload.screen.brand}', width: '17vh', minWidth: '84dp', height: '4.7vh', minHeight: '23dp', scale: 'best-fit', accessibilityLabel: 'Spotify', ...extra }]
  : []);

const footer = (screen, look) => ({
  type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '10vh', alignItems: 'center',
  items: [...(screen.tiles ? spotify(screen, { spacing: 0 }) : []), text('${payload.screen.hint}', '3.4vh', GREY, { grow: 1, shrink: 1, ...(screen.tiles && screen.brand ? { spacing: '2.4vh' } : {}) }), ...(screen.nav || []).map((n) => pill(n, look)), ...(look.own ? [mark('7vh', { spacing: '1vw' })] : [])],
});
/** One centred column: nothing to list yet, or a round Echo. */
const middle = (when, look, { idle = false } = {}) => ({
  type: 'Container', when, width: '92vw', height: '${viewport.shape == \'round\' ? \'88vh\' : \'72vh\'}', alignItems: 'center', justifyContent: 'center',
  items: [
    ...(idle ? [mark('22vh', { when: WIDE, ...(look.motion ? arrive() : {}) })] : []),
    text('${payload.screen.title}', '6vh', look.accent, { when: ROUND, textAlign: 'center' }),
    text('${payload.screen.line1}', '11vh', WHITE, { ...bold, textAlign: 'center', maxLines: 2, width: '80vw', spacing: '2vh' }),
    text('${payload.screen.line2}', '6vh', GREY, { textAlign: 'center', maxLines: 3, width: '80vw', paddingTop: '2vh' }),
  ],
});

function kitchenBody(screen, look, { fresh, wait }) {
  const from = Number(screen.from) || 0;
  const cards = (screen.cards || []).slice(from, from + PER_PAGE);
  const n = cards.length;
  if (!n) return [middle(true, look, { idle: true })];
  const s = cardSize(n);
  // Written out one by one, not bound to a list, so only a new one moves.
  const isNew = cards.map((c) => fresh(c.mark || c.badge));
  const card = (i) => {
    const at = (k) => `\${payload.screen.cards[${from + i}].${k}}`;
    const turn = isNew.slice(0, i).filter(Boolean).length;
    return {
      ...(cards[i].id && screen.nav ? touchable(['order', cards[i].id], {
        gestures: [
          swipe('right', ['ready', cards[i].id], [{ type: 'Frame', width: '100%', height: '100%', borderRadius: '10dp', backgroundColor: look.accent, items: [filled([text('Ready', s.where, GROUND, { ...bold, textAlign: 'center' })])] }]),
          { type: 'LongPress', onLongPressEnd: [{ type: 'SendEvent', arguments: ['read', cards[i].id] }] },
        ],
      }) : { type: 'Container' }),
      width: s.w, height: s.h, paddingRight: '1.2vw', paddingBottom: '2vh', ...(isNew[i] ? arrive(wait + turn * 110) : {}),
      items: [{
        type: 'Frame', width: '100%', height: '100%', backgroundColor: CARD, borderRadius: '10dp', borderWidth: '3dp', borderColor: at('colour'),
        items: [{
          type: 'Container', width: '100%', height: '100%', paddingLeft: '1.6vw', paddingRight: '1.6vw', paddingTop: '1vh',
          items: [
            {
              type: 'Container', direction: 'row', width: '100%', alignItems: 'center',
              items: [text(at('badge'), s.number, at('colour'), bold), text(at('when'), s.where, GREY, { grow: 1, shrink: 1, textAlign: 'right' })],
            },
            ...(cards[i].where ? [text(at('where'), s.where, WHITE, { fontWeight: '700' })] : []),
            text(at('items'), s.item, WHITE, { maxLines: s.lines, shrink: 1, paddingTop: '0.6vh' }),
          ],
        }],
      }],
    };
  };
  return [middle(ROUND, look), {
    type: 'Container', when: WIDE, direction: 'row', wrap: 'wrap', width: '92vw', height: '72vh',
    items: cards.map((_, i) => card(i)),
  }];
}

/** One order, opened: all of it, and one big button. */
const orderBody = (screen, look) => [{
  type: 'Container', direction: 'row', width: '92vw', height: '72vh', alignItems: 'center',
  items: [
    {
      type: 'Sequence', grow: 1, shrink: 1, height: '70vh', paddingTop: '2vh',
      items: screen.lines.map((_, i) => text(`\${payload.screen.lines[${i}]}`, '7vh', WHITE, { ...bold, maxLines: 2, paddingBottom: '2.4vh', ...(look.motion ? arrive(Math.min(i, 7) * 50) : {}) })),
    },
    touchable(['ready', screen.id], {
      width: '28vw', height: '52vh', spacing: '2vw', accessibilityLabel: 'Order ready',
      items: [{ type: 'Frame', width: '100%', height: '100%', borderRadius: '4vh', backgroundColor: look.accent, items: [filled([text('Ready', '9vh', GROUND, { ...bold, textAlign: 'center' })])] }],
    }),
  ],
}];

/** The bill as it is rung up: the last lines, and the total large beside them. */
function billBody(screen, look) {
  const { bill } = screen;
  const from = Math.max(0, bill.lines.length - 7);
  const at = (k) => `\${payload.screen.bill.${k}}`;
  return [middle(ROUND, look), {
    type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '72vh', alignItems: 'center',
    items: [
      {
        type: 'Container', width: '56vw', height: '70vh', justifyContent: 'center', paddingRight: '3vw',
        items: [
          ...(from ? [text(`${from} more above`, '3.8vh', GREY, { paddingBottom: '1vh' })] : []),
          ...bill.lines.slice(from).map((l, i) => ({
            type: 'Container', direction: 'row', width: '100%', alignItems: 'center', paddingTop: '0.8vh', paddingBottom: '0.8vh', paddingLeft: l.more ? '2.4vw' : 0,
            items: [
              text(at(`lines[${from + i}].name`), l.more ? '4.4vh' : '5.8vh', l.more ? GREY : WHITE, { ...(l.more ? {} : { fontWeight: '700' }), grow: 1, shrink: 1 }),
              ...(l.price ? [text(at(`lines[${from + i}].price`), l.more ? '4.4vh' : '5.8vh', l.more ? GREY : WHITE, { textAlign: 'right', spacing: '1.6vw' })] : []),
            ],
          })),
        ],
      },
      {
        type: 'Frame', width: '36vw', height: '56vh', borderRadius: '4vh', backgroundColor: bill.paid ? look.accent : CARD,
        items: [filled([
          text(at('label'), '5.4vh', bill.paid ? GROUND : GREY, { fontWeight: '700', textAlign: 'center' }),
          text(at('total'), bill.total.length > 8 ? '11vh' : '15vh', bill.paid ? GROUND : look.accent, { ...bold, textAlign: 'center' }),
          ...(bill.change ? [text(`Change ${at('change')}`, '5vh', GROUND, { fontWeight: '700', textAlign: 'center' })] : bill.saved ? [text(`You save ${at('saved')}`, '4.4vh', GREY, { textAlign: 'center' })] : []),
        ])],
      },
    ],
  }];
}

function customerBody(screen, look, { fresh, wait }) {
  if (screen.bill) return billBody(screen, look);
  if (!(screen.ready || []).length && !(screen.making || []).length) return [middle(true, look, { idle: true })];
  const column = (title, name, width, colour, size, moves) => ({
    type: 'Container', width, height: '72vh', paddingRight: '2vw',
    items: [
      text(title, '5vh', colour, { fontWeight: '700' }),
      {
        type: 'Container', direction: 'row', wrap: 'wrap', width: '100%', height: '62vh',
        items: (screen[name] || []).map((n, i) => ({
          type: 'Container', width: '50%', ...(moves && fresh(n) ? pop(wait + i * 90) : {}),
          items: [text(`\${payload.screen.${name}[${i}]}`, size, colour, bold)],
        })),
      },
    ],
  });
  return [middle(ROUND, look), {
    type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '72vh', paddingTop: '1vh',
    items: [
      column('Please collect', 'ready', '54vw', look.accent, '18vh', true),
      column('Being made', 'making', '38vw', WHITE, '11vh', false),
    ],
  }];
}

const key = (name, send, look, main = false) => touchable(send, {
  width: '12vh', height: '12vh', spacing: '1vw', accessibilityLabel: KEY_NAMES[name],
  items: [{
    type: 'Frame', width: '100%', height: '100%', borderRadius: '6vh', backgroundColor: main ? look.accent : CARD,
    items: [filled([icon(name, '6.6vh', main ? GROUND : WHITE)], { alignItems: 'center' })],
  }],
});
/** Quieter, back, play or pause, next, louder; and like, where there is room. */
const keys = (screen, look, { like = false } = {}) => ({
  type: 'Container', direction: 'row', alignItems: 'center', paddingTop: '1.6vh',
  items: ['quieter', 'previous', screen.playing ? 'pause' : 'play', 'next', 'louder', ...(like && screen.liked ? ['like'] : [])].map((k) => key(k, ['media', k], look, k === 'play' || k === 'pause')),
});
/** Where the music comes out; touch it to choose another. */
const outputKey = (look, extra) => touchable(['media', 'speakers'], {
  height: '12.4vh', paddingTop: '2.4vh', accessibilityLabel: 'Choose a speaker', ...extra,
  items: [{
    type: 'Frame', height: '10vh', borderRadius: '5vh', backgroundColor: CARD,
    items: [{ type: 'Container', direction: 'row', height: '100%', alignItems: 'center', paddingLeft: '2.8vh', paddingRight: '3.4vh', items: [icon('speaker', '5.6vh', look.accent), text('${payload.screen.output}', '4.4vh', WHITE, { fontWeight: '600', maxWidth: '32vw', spacing: '1.4vh' })] }],
  }],
});

function playingBody(screen, look) {
  // Spotify not connected, or a customer's Echo: nothing to press.
  if (!screen.controls) return [middle(true, look, { idle: true })];
  const cover = /^https:/.test(screen.image || '');
  const song = screen.duration ? [slider('song', Math.min(1, (screen.progress || 0) / screen.duration), ['media', 'seek'], look, { perSecond: screen.playing ? 1000 / screen.duration : 0, label: 'Move through the song' })] : [];
  return [
    {
      type: 'Container', when: ROUND, width: '92vw', height: '88vh', alignItems: 'center', justifyContent: 'center',
      items: [
        text('${payload.screen.line1}', '9vh', WHITE, { ...bold, textAlign: 'center', maxLines: 2, width: '74vw' }),
        text('${payload.screen.line2}', '5.4vh', GREY, { textAlign: 'center', width: '74vw', paddingTop: '1vh' }),
        ...spotify(screen, { spacing: '2.4vh' }),
        keys(screen, look),
        outputKey(look),
      ],
    },
    {
      type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '72vh', alignItems: 'center',
      items: [
        // Spotify's artwork: whole, still, with nothing on top of it.
        ...(cover ? [touchable(null, { // onSinglePress below is its tap
          width: '56vh', height: '56vh', accessibilityLabel: 'Tap to play or pause, swipe left for the next song, tap twice to like it',
          gestures: [
            { type: 'DoublePress', onDoublePress: [{ type: 'SendEvent', arguments: ['media', 'like'] }], onSinglePress: [{ type: 'SendEvent', arguments: ['media', screen.playing ? 'pause' : 'play'] }] },
            swipe('left', ['media', 'next']),
          ],
          items: [{ type: 'Image', source: '${payload.screen.image}', width: '100%', height: '100%', scale: 'best-fit', borderRadius: '8dp' }],
        })] : []),
        {
          type: 'Container', grow: 1, shrink: 1, spacing: '4vw',
          items: [
            text('${payload.screen.line1}', '7.6vh', WHITE, { ...bold, maxLines: 2 }),
            text('${payload.screen.line2}', '4.8vh', GREY, { paddingTop: '0.6vh' }),
            ...spotify(screen, { align: 'left', spacing: '2.2vh' }),
            ...song,
            keys(screen, look, { like: true }),
            outputKey(look, { alignSelf: 'start' }),
          ],
        },
      ],
    },
  ];
}

/** Tiles to touch: speakers, playlists or the songs coming next. */
const tiles = (look, height, items, columns, when) => ({
  type: 'GridSequence', when, height, childWidths: columns, childHeight: '19vh',
  // A round Echo cuts the corners off: narrower, and clear of the top.
  ...(when === ROUND ? { width: '74vw', alignSelf: 'center', paddingTop: '14vh', paddingBottom: '14vh' } : { width: '92vw' }),
  items: items.map((t, i) => touchable(t.active ? null : t.send, {
    width: '100%', height: '100%', paddingRight: '1.4vw', paddingBottom: '2vh', accessibilityLabel: `${t.name}. ${t.about || ''}`, ...(look.motion && !t.image ? arrive(Math.min(i, 7) * 50) : {}), // covers never move
    items: [{
      type: 'Frame', width: '100%', height: '100%', borderRadius: '2.4vh', backgroundColor: CARD, borderWidth: '3dp', borderColor: t.active ? look.accent : CARD,
      items: [{
        type: 'Container', direction: 'row', width: '100%', height: '100%', alignItems: 'center', paddingLeft: '2.4vh', paddingRight: '2vw',
        items: [
          ...(t.image ? [{ type: 'Image', source: `\${payload.screen.tiles[${i}].image}`, width: '12vh', height: '12vh', scale: 'best-fit', borderRadius: '4dp' }] : []),
          ...(t.icon ? [icon(t.icon, '8vh', t.active ? look.accent : t.asleep ? GREY : WHITE)] : []),
          {
            type: 'Container', grow: 1, shrink: 1, spacing: '2.4vh',
            items: [
              text(`\${payload.screen.tiles[${i}].name}`, '5vh', t.asleep ? GREY : WHITE, bold),
              // A speaker's picture says what it is: only what it is doing is written.
              ...(t.icon ? (t.active || t.asleep ? [text(t.active ? 'Playing' : 'Asleep', '3.6vh', t.active ? look.accent : GREY)] : []) : [text(`\${payload.screen.tiles[${i}].about}`, '3.6vh', GREY)]),
            ],
          },
        ],
      }],
    }],
  })),
});
const tilesBody = (screen, look) => [
  ...spotify(screen, { when: ROUND, position: 'absolute', left: '41.5vw', top: '5vh' }),
  ...(screen.volume == null ? [] : [{
    type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '12vh', alignItems: 'center',
    items: [icon('volume', '7vh', WHITE), { type: 'Container', grow: 1, shrink: 1, spacing: '1.6vw', items: [slider('volume', screen.volume / 100, ['media', 'volume'], look, { label: 'Volume' })] }],
  }]),
  tiles(look, screen.volume == null ? '72vh' : '60vh', screen.tiles, ['48.5%', '48.5%'], WIDE),
  tiles(look, '88vh', screen.tiles.slice(0, 8), ['96%'], ROUND),
];

/** Numbered steps, or things to say. */
const stepsBody = (screen, look) => [{
  type: 'Container', width: '92vw', height: '${viewport.shape == \'round\' ? \'88vh\' : \'72vh\'}', justifyContent: 'center', data: '${payload.screen.steps}',
  items: [text('${data}', '${viewport.shape == \'round\' ? \'5vh\' : \'6vh\'}', WHITE, { maxLines: 2, paddingBottom: '2.4vh', textAlign: '${viewport.shape == \'round\' ? \'center\' : \'left\'}', ...(look.motion ? arrive(120) : {}) })],
}];

/** Which screen is this Echo? One big button each; saying it works too. */
const chooseBody = (screen, look) => [{
  type: 'Container', width: '92vw', height: '${viewport.shape == \'round\' ? \'88vh\' : \'72vh\'}', justifyContent: 'center', alignItems: '${viewport.shape == \'round\' ? \'center\' : \'start\'}', data: '${payload.screen.choices}',
  items: [{
    ...touchable(['choose', '${data.role}']), width: '${viewport.shape == \'round\' ? \'72vw\' : \'92vw\'}', height: '20vh', paddingBottom: '3vh',
    accessibilityLabel: '${data.label}',
    ...(look.motion ? arrive(120) : {}),
    items: [{
      type: 'Frame', width: '100%', height: '17vh', borderRadius: '3vh', backgroundColor: look.accent,
      items: [{ type: 'Container', direction: 'row', width: '100%', height: '100%', alignItems: 'center', paddingLeft: '4vh', items: [icon('${data.icon}', '9vh', GROUND), text('${data.label}', '7vh', GROUND, { ...bold, grow: 1, shrink: 1, spacing: '3vh' })] }],
    }],
  }],
}];

const BODIES = { kitchen: kitchenBody, customer: customerBody, nowplaying: playingBody, order: orderBody, tiles: tilesBody, steps: stepsBody, choose: chooseBody };
const PLAIN = { own: false, accent: LIME, logo: null, motion: true };

/**
 * This page's name, with what is on it: the Echo sends it back with its next
 * request, which tells what is new since. No state is kept here.
 */
const listed = (role, screen) => (role === 'kitchen' ? (screen.cards || []).map((c) => c.mark || c.badge) : role === 'customer' ? screen.ready || [] : role === 'nowplaying' && screen.track ? [screen.track] : []).map((n) => String(n).replace(/\W/g, ''));
/**
 * ... and a mark of everything on it, so a screen that asks again and has
 * nothing new is not drawn again. A song's own line moves by itself: only a jump
 * of 20 seconds or so counts.
 */
function screenMark(screen) {
  const { progress, ...rest } = screen;
  const at = !progress ? 0 : Math.round((screen.playing ? Date.now() - progress : progress) / 20000);
  return `_${crypto.createHash('sha256').update(JSON.stringify([rest, at])).digest('hex').slice(0, 12)}`;
}
const screenToken = (role, screen) => [`vesopa-play-${role}`, ...listed(role, screen), screenMark(screen)].join('.');

function screenDocument({ role, screen, refreshMs = 0, idleMs, maxVersion, shown = null, opened = false }) {
  const look = { ...PLAIN, ...screen.look };
  const [page, ...before] = String(shown || '').split('.');
  const same = page === `vesopa-play-${role}`;
  const how = {
    wait: opened && look.motion ? OPENING_MS - 300 : 0,
    fresh: (n) => Boolean(n) && look.motion && (opened || !same || !before.includes(String(n).replace(/\W/g, ''))),
  };
  const whole = {
    type: 'Container', width: '100vw', height: '100vh', paddingLeft: '4vw', paddingTop: '${viewport.shape == \'round\' ? \'6vh\' : \'4vh\'}',
    items: [header(screen, look), ...(BODIES[role] || BODIES.nowplaying)(screen, look, how), footer(screen, look)],
  };
  const buttons = screen.bar || [];
  return {
    type: 'APL',
    version: aplVersion(maxVersion),
    theme: 'dark',
    background: GROUND,
    settings: { idleTimeout: idleMs },
    graphics: GRAPHICS,
    // On its own sequencer, so a touch does not stop the screen refreshing.
    onMount: refreshMs ? [{
      type: 'Sequential',
      sequencer: 'refresh',
      // The lock keeps the screen up: without it the Echo closed the page after
      // idleMs, and a kitchen's orders stopped.
      screenLock: true,
      repeatCount: Math.floor(REFRESH_FOR_MS / refreshMs),
      commands: [{ type: 'Idle', delay: refreshMs }, { type: 'SendEvent', arguments: ['refresh'] }],
    }] : [],
    mainTemplate: {
      parameters: ['payload'],
      items: [{
        type: 'Container', width: '100vw', height: '100vh',
        items: [
          ...(buttons.length ? [{ type: 'TouchWrapper', width: '100vw', height: '100vh', accessibilityLabel: 'Touch for the buttons', onPress: [showBar()], items: [whole] }, bar({ buttons })] : [whole]),
          ...(opened && look.motion ? [opening()] : []),
        ],
      }],
    },
  };
}

module.exports = { screenDocument, bar, showBar, icon, WHITE, GRAPHICS, screenToken, PER_PAGE, aplVersion, AMBER, LIME, REFRESH_FOR_MS };
