/**
 * Adverts on an Echo Show (owner, 2026-12-22: audio and video on the customer
 * display, "and kitchen display needs to play adverts as well").
 *
 * The same pictures and films as every other customer display (back office,
 * Devices > Customer display adverts; src/display_adverts.js), in the same
 * order. They play above a strip with the screen's own words:
 *   customer  always, with the film's sound
 *   kitchen   only while no order is waiting, and silent; the first order
 *             takes the whole screen back (src/play_alexa.js)
 *
 * The screen asks for fresh words by itself. Those are put into the strip with
 * ExecuteCommands instead of drawing the page again, which would start the film
 * from the beginning each time. The timer and the adverts each have their own
 * sequencer, so neither they nor a touch stop one another.
 */
'use strict';

const crypto = require('crypto');
const { aplVersion, pill, GRAPHICS, LIME } = require('./play_alexa_screens');

const START_DELAY_MS = 4000; // let Alexa finish speaking before a film's sound
const REFRESH_FOR_MS = 24 * 3600000;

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

/** Names this exact page: another role, or a changed advert, is another page. */
const advertToken = (role, adverts, look = {}) =>
  `vesopa-play-adverts-${role}-${crypto.createHash('sha256').update(JSON.stringify([adverts, look.accent || ''])).digest('hex').slice(0, 16)}`;

function advertDocument({ role, adverts, look = {}, nav = [], refreshMs, idleMs, maxVersion }) {
  const audioTrack = role === 'customer' ? 'foreground' : 'none';
  const many = adverts.length > 1;
  const next = (i) => ({ type: 'SetPage', componentId: 'adverts', position: 'absolute', value: (i + 1) % adverts.length });
  const source = (a) => ({ url: a.url, repeatCount: many ? 0 : -1 });

  // What starts when advert i comes up. A film moves on from its own onEnd.
  const others = (i) => adverts.map((o, k) => (k !== i && o.kind === 'video' ? { type: 'ControlMedia', componentId: `advert${k}`, command: 'pause' } : null)).filter(Boolean);
  const start = (a, i) => {
    if (a.kind === 'video') return [{ type: 'PlayMedia', componentId: `advert${i}`, audioTrack, source: [source(a)] }];
    return many ? [{ type: 'Idle', delay: a.seconds * 1000 }, next(i)] : [];
  };
  const run = (commands, extra = {}) => ({ type: 'Sequential', sequencer: 'adverts', commands, ...extra });

  const page = (a, i) => (a.kind === 'video'
    ? {
      type: 'Video', id: `advert${i}`, width: '100%', height: '100%', scale: 'best-fit', autoplay: false, audioTrack, source: [source(a)],
      onEnd: many ? [run([next(i)])] : [],
      onTrackFail: many ? [run([{ type: 'Idle', delay: 1000 }, next(i)])] : [],
    }
    : { type: 'Image', id: `advert${i}`, width: '100%', height: '100%', scale: 'best-fit', align: 'center', source: a.url });

  const words = (id, props) => ({ type: 'Text', id, text: `\${payload.screen.${id}}`, maxLines: 1, textAlign: '${viewport.shape == \'round\' ? \'center\' : \'left\'}', ...props });
  return {
    type: 'APL',
    version: aplVersion(maxVersion),
    theme: 'dark',
    graphics: Object.fromEntries(nav.filter((n) => n.icon).map((n) => [n.icon, GRAPHICS[n.icon]])),
    settings: { idleTimeout: idleMs },
    onMount: [{
      type: 'Parallel',
      commands: [
        run(start(adverts[0], 0), { delay: START_DELAY_MS }),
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
          width: '100%',
          height: '100%',
          items: [
            {
              type: 'Pager',
              id: 'adverts',
              width: '100vw',
              height: '76vh',
              // A finger can turn the page too; onPageChanged carries on from there.
              navigation: many ? 'wrap' : 'none',
              items: adverts.map(page),
              onPageChanged: many ? adverts.map((a, i) => run([...others(i), ...start(a, i)], { when: `\${event.source.value == ${i}}` })) : [],
            },
            {
              type: 'Container',
              direction: 'row',
              width: '100vw',
              height: '24vh',
              paddingLeft: '4vw',
              paddingRight: '4vw',
              alignItems: 'center',
              items: [
                {
                  type: 'Container',
                  grow: 1,
                  shrink: 1,
                  items: [
                    words('title', { color: look.accent || LIME, fontSize: '3.6vh', fontWeight: '700' }),
                    words('line1', { color: '#F5F5F0', fontSize: '8vh', fontWeight: '800' }),
                    words('line2', { color: '#B8B8AE', fontSize: '4vh' }),
                  ],
                },
                // The kitchen's Echo is the staff's, adverts or not.
                ...nav.map((n) => pill(n, { accent: look.accent || LIME })),
              ],
            },
          ],
        }],
      }],
    },
  };
}

/** New words for the strip. A value here is evaluated by APL, so no `${`. */
const advertWords = (screen) => ['title', 'line1', 'line2'].map((k) => (
  { type: 'SetValue', componentId: k, property: 'text', value: String(screen[k] || '').replace(/\$\{/g, '$ {') }));

/**
 * Stop where they are: a new command on the adverts' sequencer ends the one
 * that would move to the next page, and any film is paused.
 */
const pauseAdverts = (adverts) => [
  { type: 'Idle', delay: 1, sequencer: 'adverts' },
  ...adverts.map((a, i) => (a.kind === 'video' ? { type: 'ControlMedia', componentId: `advert${i}`, command: 'pause' } : null)).filter(Boolean),
];

module.exports = { playable, advertToken, advertDocument, advertWords, pauseAdverts };
