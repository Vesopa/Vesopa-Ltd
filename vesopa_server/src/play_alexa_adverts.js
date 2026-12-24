/**
 * Adverts on an Echo Show (owner, 2026-12-22: audio and video on the customer
 * display, "and kitchen display needs to play adverts as well").
 *
 * The same pictures and films as every other customer display (back office,
 * Devices > Customer display adverts; src/display_adverts.js), in the same
 * order. They have the whole screen:
 *   customer  always, with the film's sound
 *   kitchen   only while no order is waiting, and silent; the first order
 *             takes the whole screen back (src/play_alexa.js)
 *
 * The screen's own words, and its buttons, are in a bar over the foot of them
 * (play_alexa_screens.js), which comes up when there is news or somebody
 * touches the screen, and goes by itself. The buttons: pause or play, the next
 * advert, and the other screens.
 *
 * The screen asks for fresh words by itself. Those are put into the bar with
 * ExecuteCommands instead of drawing the page again, which would start the film
 * from the beginning each time. The timer, the bar and the adverts each have
 * their own sequencer, so neither they nor a touch stop one another.
 */
'use strict';

const crypto = require('crypto');
const { aplVersion, bar, showBar, icon, WHITE, GRAPHICS, LIME, REFRESH_FOR_MS } = require('./play_alexa_screens');

const START_DELAY_MS = 4000; // let Alexa finish speaking before a film's sound
const PAUSED_MS = 5 * 60000; // paused by touch, which a customer may do: they carry on by themselves
const PAGE = 2; // raise it when the page itself changes, so an Echo showing the old one is sent the new

/** Alexa fetches media over https only, and not from the venue's own network. */
function playable(adverts, base) {
  const out = [];
  for (const a of adverts || []) {
    let u;
    try { u = new URL(a.url, base); } catch { continue; }
    if (u.protocol !== 'https:' || /\.webm$/i.test(u.pathname)) continue;
    if (a.kind !== 'video' && a.kind !== 'image') continue;
    out.push({ kind: a.kind, url: u.href, seconds: Math.min(120, Math.max(3, Number(a.seconds) || 10)) });
  }
  return out;
}

/** Names this exact page: another role, a changed advert or other buttons are another page. */
const advertToken = (role, adverts, look = {}, nav = []) =>
  `vesopa-play-adverts-${role}-${crypto.createHash('sha256').update(JSON.stringify([PAGE, adverts, look.accent || '', nav.map((n) => n.send)])).digest('hex').slice(0, 16)}`;

const run = (commands, extra = {}) => ({ type: 'Sequential', sequencer: 'adverts', commands, ...extra });
const stage = (property, value) => ({ type: 'SetValue', componentId: 'stage', property, value });
const next = (adverts, i) => ({ type: 'SetPage', componentId: 'adverts', position: 'absolute', value: (i + 1) % adverts.length });

function advertDocument({ role, adverts, look = {}, nav = [], refreshMs, idleMs, maxVersion }) {
  const audioTrack = role === 'customer' ? 'foreground' : 'none';
  const many = adverts.length > 1;
  const source = (a) => ({ url: a.url, repeatCount: many ? 0 : -1 });

  // What starts when advert i comes up. A film moves on from its own onEnd.
  const others = (i) => adverts.map((o, k) => (k !== i && o.kind === 'video' ? { type: 'ControlMedia', componentId: `advert${k}`, command: 'pause' } : null)).filter(Boolean);
  const start = (a, i) => {
    if (a.kind === 'video') return [{ type: 'PlayMedia', componentId: `advert${i}`, audioTrack, source: [source(a)] }];
    return many ? [{ type: 'Idle', delay: a.seconds * 1000 }, next(adverts, i)] : [];
  };

  // On from where they stopped: a film plays on, a picture has its time again.
  const resume = [
    stage('paused', false),
    ...adverts.map((a, i) => (a.kind === 'video'
      ? { type: 'ControlMedia', componentId: `advert${i}`, command: 'play', when: `\${page == ${i}}` }
      : { type: 'Sequential', when: `\${page == ${i}}`, commands: start(a, i) })),
  ];
  const film = adverts.some((a) => a.kind === 'video');
  const buttons = [
    ...(many || film ? [{
      label: '${paused ? \'Play the adverts\' : \'Pause the adverts\'}',
      picture: [icon('play', '8vh', WHITE, { display: '${paused ? \'normal\' : \'none\'}' }), icon('pause', '8vh', WHITE, { display: '${paused ? \'none\' : \'normal\'}' })],
      press: [{ type: 'Select', commands: [run(resume, { when: '${paused}' }), { type: 'Sequential', commands: pauseAdverts(adverts, [{ type: 'Idle', delay: PAUSED_MS }, ...resume]) }] }, showBar()],
    }] : []),
    ...(many ? [{ label: 'Next advert', icon: 'next', press: [nextAdvert, showBar()] }] : []),
    ...nav,
  ];

  const page = (a, i) => ({ type: 'TouchWrapper', width: '100%', height: '100%', accessibilityLabel: 'Touch for the buttons', onPress: [showBar()], items: [shown(a, i)] });
  const shown = (a, i) => (a.kind === 'video'
    ? {
      type: 'Video', id: `advert${i}`, width: '100%', height: '100%', scale: 'best-fit', autoplay: false, audioTrack, source: [source(a)],
      onEnd: many ? [run([next(adverts, i)])] : [],
      onTrackFail: many ? [run([{ type: 'Idle', delay: 1000 }, next(adverts, i)])] : [],
    }
    : { type: 'Image', id: `advert${i}`, width: '100%', height: '100%', scale: 'best-fit', align: 'center', source: a.url });

  const words = (id, props) => ({ type: 'Text', id, text: `\${payload.screen.${id}}`, maxLines: 1, textAlign: '${viewport.shape == \'round\' ? \'center\' : \'left\'}', ...props });
  return {
    type: 'APL',
    version: aplVersion(maxVersion),
    theme: 'dark',
    graphics: Object.fromEntries(['play', 'pause', 'next', ...nav.map((n) => n.icon)].map((k) => [k, GRAPHICS[k]])),
    settings: { idleTimeout: idleMs },
    onMount: [{
      type: 'Parallel',
      commands: [
        run(start(adverts[0], 0), { delay: START_DELAY_MS }),
        showBar(START_DELAY_MS + 6000),
        {
          type: 'Sequential',
          sequencer: 'refresh',
          screenLock: true,
          repeatCount: Math.floor(REFRESH_FOR_MS / refreshMs),
          commands: [{ type: 'Idle', delay: refreshMs }, { type: 'SendEvent', arguments: ['refresh'] }],
        },
      ],
    }],
    mainTemplate: {
      parameters: ['payload'],
      items: [{
        type: 'Frame',
        width: '100vw',
        height: '100vh',
        backgroundColor: '#111111',
        items: [{
          type: 'Container',
          id: 'stage',
          width: '100%',
          height: '100%',
          bind: [{ name: 'paused', type: 'boolean', value: false }, { name: 'page', type: 'number', value: 0 }],
          items: [
            {
              type: 'Pager',
              id: 'adverts',
              width: '100vw',
              height: '100vh',
              // A finger can turn the page too; onPageChanged carries on from there.
              navigation: many ? 'wrap' : 'none',
              items: adverts.map(page),
              onPageChanged: many ? [stage('page', '${event.source.value}'), stage('paused', false), ...adverts.map((a, i) => run([...others(i), ...start(a, i)], { when: `\${event.source.value == ${i}}` }))] : [],
            },
            bar({
              up: true,
              buttons,
              words: [
                words('title', { color: look.accent || LIME, fontSize: '3.6vh', fontWeight: '700' }),
                // By the width, which it shares with the buttons.
                words('line1', { color: WHITE, fontSize: '${viewport.shape == \'round\' ? \'7vh\' : \'3.6vw\'}', fontWeight: '800' }),
                words('line2', { color: '#B8B8AE', fontSize: '4vh' }),
              ],
            }),
          ],
        }],
      }],
    },
  };
}

/** New words for the bar. A value here is evaluated by APL, so no `${`. */
const advertWords = (screen) => ['title', 'line1', 'line2'].map((k) => (
  { type: 'SetValue', componentId: k, property: 'text', value: String(screen[k] || '').replace(/\$\{/g, '$ {') }));

/**
 * Stop where they are: a new command on the adverts' sequencer ends the one
 * that would move to the next page, and any film is paused. `then` is what that
 * sequencer does next.
 */
const pauseAdverts = (adverts, then = [{ type: 'Idle', delay: 1 }]) => [
  run(then),
  ...adverts.map((a, i) => (a.kind === 'video' ? { type: 'ControlMedia', componentId: `advert${i}`, command: 'pause' } : null)).filter(Boolean),
  stage('paused', true),
];
const nextAdvert = { type: 'SetPage', componentId: 'adverts', position: 'relative', value: 1 };

module.exports = { playable, advertToken, advertDocument, advertWords, pauseAdverts, nextAdvert };
