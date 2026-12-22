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
 * options"). Everything sent back is a UserEvent that play_alexa.js answers;
 * a customer's screen has none but swiping through the adverts.
 *   an order     tap: open it; swipe right: ready; hold: Alexa reads it out
 *   the cover    tap: play or pause; swipe left: next song; double tap: like
 *   the song and volume lines: drag, or touch where it should be
 *   speakers, playlists, what is next: tap one
 */
'use strict';

const GROUND = '#111111';
const CARD = '#20201D';
const PER_PAGE = 6; // orders on one page
const LIME = '#C6E24A';
const AMBER = '#F5B301';
const WHITE = '#F5F5F0';
const GREY = '#B8B8AE';
const NEWEST = '2023.3';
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
/** The buttons under a song, on a 24 x 24 grid. */
const KEYS = {
  quieter: 'M4 9L4 15L8 15L13 20L13 4L8 9ZM16 11L22 11L22 13L16 13Z',
  previous: 'M6 6L8 6L8 18L6 18ZM19 6L19 18L9.5 12Z',
  play: 'M8 5L19 12L8 19Z',
  pause: 'M6 5L10 5L10 19L6 19ZM14 5L18 5L18 19L14 19Z',
  next: 'M5 6L14.5 12L5 18ZM16 6L18 6L18 18L16 18Z',
  louder: 'M4 9L4 15L8 15L13 20L13 4L8 9ZM16 11L18 11L18 9L20 9L20 11L22 11L22 13L20 13L20 15L18 15L18 13L16 13Z',
};
for (const [name, pathData] of Object.entries(KEYS)) {
  GRAPHICS[name] = { type: 'AVG', version: '1.0', width: 24, height: 24, parameters: [{ name: 'ink', type: 'color', default: WHITE }], items: [{ type: 'path', pathData, fill: '${ink}' }] };
}
const KEY_NAMES = { quieter: 'Quieter', previous: 'Back one song', play: 'Play', pause: 'Pause', next: 'Next song', louder: 'Louder' };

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
    text('${payload.screen.title}', '5vh', look.accent, { fontWeight: '700', grow: 1, shrink: 1, spacing: look.own && !screen.playing ? 0 : '1.2vw' }),
    look.logo
      ? { type: 'Image', source: '${payload.screen.look.logo}', width: '30vw', height: '9vh', scale: 'best-fit', align: 'right', accessibilityLabel: '${payload.screen.venue}' }
      : text('${payload.screen.venue}', '4vh', GREY, { textAlign: 'right', maxWidth: '40vw' }),
  ],
});
/** Where else this Echo can go: [{ label, send, main }], staff screens only. */
const pill = (n, look) => touchable(n.send, {
  height: '9.6vh', spacing: '1vw', accessibilityLabel: n.label,
  items: [{
    type: 'Frame', height: '100%', borderRadius: '4.8vh', backgroundColor: n.main ? look.accent : CARD,
    items: [{ type: 'Container', height: '100%', justifyContent: 'center', paddingLeft: '2.6vh', paddingRight: '2.6vh', items: [text(n.label, '4vh', n.main ? GROUND : WHITE, { fontWeight: '700' })] }],
  }],
});
const footer = (screen, look) => ({
  type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '10vh', alignItems: 'center',
  items: [text('${payload.screen.hint}', '3.4vh', GREY, { grow: 1, shrink: 1 }), ...(screen.nav || []).map((n) => pill(n, look)), ...(look.own ? [mark('7vh', { spacing: '1vw' })] : [])],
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
  const isNew = cards.map((c) => fresh(c.badge));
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

function customerBody(screen, look, { fresh, wait }) {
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
    items: [filled([{
      type: 'VectorGraphic', width: '6.6vh', height: '6.6vh', scale: 'best-fit', source: name, ink: main ? GROUND : WHITE,
    }], { alignItems: 'center' })],
  }],
});
/** Quieter, back, play or pause, next, louder. */
const keys = (screen, look) => ({
  type: 'Container', direction: 'row', alignItems: 'center', paddingTop: '1.6vh',
  items: ['quieter', 'previous', screen.playing ? 'pause' : 'play', 'next', 'louder'].map((k) => key(k, ['media', k], look, k === 'play' || k === 'pause')),
});
/** Where the music comes out; touch it to choose another. */
const outputKey = (width) => touchable(['media', 'speakers'], {
  width, height: '12vh', paddingTop: '2.4vh', accessibilityLabel: 'Choose a speaker',
  items: [{ type: 'Frame', width: '100%', height: '9.6vh', borderRadius: '4.8vh', borderWidth: '2dp', borderColor: '#4A4A44', backgroundColor: GROUND, items: [filled([text('${payload.screen.output}', '4vh', WHITE, { fontWeight: '600' })], { paddingLeft: '3vh', paddingRight: '3vh' })] }],
});

function playingBody(screen, look, { wait, fresh }) {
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
        keys(screen, look),
        outputKey('60vw'),
      ],
    },
    {
      type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '72vh', alignItems: 'center',
      items: [
        // Spotify's artwork: whole, with nothing on top of it.
        ...(cover ? [touchable(null, { // onSinglePress below is its tap
          width: '56vh', height: '56vh', accessibilityLabel: 'Tap to play or pause, swipe left for the next song, tap twice to like it',
          gestures: [
            { type: 'DoublePress', onDoublePress: [{ type: 'SendEvent', arguments: ['media', 'like'] }], onSinglePress: [{ type: 'SendEvent', arguments: ['media', screen.playing ? 'pause' : 'play'] }] },
            swipe('left', ['media', 'next']),
          ],
          ...(fresh(screen.track) ? arrive(wait) : {}),
          items: [{ type: 'Image', source: '${payload.screen.image}', width: '100%', height: '100%', scale: 'best-fit', borderRadius: '8dp' }],
        })] : []),
        {
          type: 'Container', grow: 1, shrink: 1, spacing: '4vw',
          items: [
            text('${payload.screen.line1}', '7.6vh', WHITE, { ...bold, maxLines: 2 }),
            text('${payload.screen.line2}', '4.8vh', GREY, { paddingTop: '0.6vh' }),
            ...song,
            keys(screen, look),
            outputKey('100%'),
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
    width: '100%', height: '100%', paddingRight: '1.4vw', paddingBottom: '2vh', accessibilityLabel: t.name, ...(look.motion ? arrive(Math.min(i, 7) * 50) : {}),
    items: [{
      type: 'Frame', width: '100%', height: '100%', borderRadius: '2.4vh', backgroundColor: CARD, borderWidth: '3dp', borderColor: t.active ? look.accent : CARD,
      items: [{
        type: 'Container', direction: 'row', width: '100%', height: '100%', alignItems: 'center', paddingLeft: '2.4vh', paddingRight: '2vw',
        items: [
          ...(t.image ? [{ type: 'Image', source: `\${payload.screen.tiles[${i}].image}`, width: '12vh', height: '12vh', scale: 'best-fit', borderRadius: '4dp' }] : []),
          {
            type: 'Container', grow: 1, shrink: 1, spacing: '2.4vh',
            items: [
              text(`\${payload.screen.tiles[${i}].name}`, '5vh', t.asleep ? GREY : WHITE, bold),
              text(`\${payload.screen.tiles[${i}].about}`, '3.6vh', t.active ? look.accent : GREY),
            ],
          },
        ],
      }],
    }],
  })),
});
const tilesBody = (screen, look) => [
  ...(screen.volume == null ? [] : [{
    type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '12vh', alignItems: 'center',
    items: [text('Volume', '4.4vh', WHITE, { fontWeight: '700', paddingRight: '2vw' }), { type: 'Container', grow: 1, shrink: 1, items: [slider('volume', screen.volume / 100, ['media', 'volume'], look, { label: 'Volume' })] }],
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
      items: [{ type: 'Container', width: '100%', height: '100%', justifyContent: 'center', items: [text('${data.label}', '7vh', GROUND, { ...bold, textAlign: 'center' })] }],
    }],
  }],
}];

const BODIES = { kitchen: kitchenBody, customer: customerBody, nowplaying: playingBody, order: orderBody, tiles: tilesBody, steps: stepsBody, choose: chooseBody };
const PLAIN = { own: false, accent: LIME, logo: null, motion: true };

/**
 * This page's name, with what is on it: the Echo sends it back with its next
 * request, which tells what is new since. No state is kept here.
 */
const listed = (role, screen) => (role === 'kitchen' ? (screen.cards || []).map((c) => c.badge) : role === 'customer' ? screen.ready || [] : role === 'nowplaying' && screen.track ? [screen.track] : []).map((n) => String(n).replace(/\W/g, ''));
const screenToken = (role, screen) => [`vesopa-play-${role}`, ...listed(role, screen)].join('.');

function screenDocument({ role, screen, refreshMs = 0, idleMs, maxVersion, shown = null, opened = false }) {
  const look = { ...PLAIN, ...screen.look };
  const [page, ...before] = String(shown || '').split('.');
  const same = page === `vesopa-play-${role}`;
  const how = {
    wait: opened && look.motion ? OPENING_MS - 300 : 0,
    fresh: (n) => Boolean(n) && look.motion && (opened || !same || !before.includes(String(n).replace(/\W/g, ''))),
  };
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
      repeatCount: Math.floor(idleMs / refreshMs),
      commands: [{ type: 'Idle', delay: refreshMs }, { type: 'SendEvent', arguments: ['refresh'] }],
    }] : [],
    mainTemplate: {
      parameters: ['payload'],
      items: [{
        type: 'Container', width: '100vw', height: '100vh',
        items: [{
          type: 'Container', width: '100vw', height: '100vh', paddingLeft: '4vw', paddingTop: '${viewport.shape == \'round\' ? \'6vh\' : \'4vh\'}',
          items: [header(screen, look), ...(BODIES[role] || BODIES.nowplaying)(screen, look, how), footer(screen, look)],
        }, ...(opened && look.motion ? [opening()] : [])],
      }],
    },
  };
}

module.exports = { screenDocument, pill, screenToken, PER_PAGE, aplVersion, AMBER, LIME };
