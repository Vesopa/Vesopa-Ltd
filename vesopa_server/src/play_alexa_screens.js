/**
 * The Echo Show screens (APL) for Vesopa Play: kitchen, customer, now playing,
 * and the page of instructions (linking and help).
 *
 * Sizes are in vh/vw so the same page fits the first Echo Show (1024 x 600),
 * the Show 5 (960 x 480), the Show 8 and 10 (1280 x 800) and the Show 15. A
 * round Echo gets one centred column. Words come from the data source: APL
 * gives a parameter named `payload` the whole of `datasources`, so what is
 * read here as payload.screen is sent as { screen }.
 */
'use strict';

const GROUND = '#111111';
const CARD = '#20201D';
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

const text = (value, size, color, extra = {}) => ({ type: 'Text', text: value, fontSize: size, color, maxLines: 1, ...extra });
const bold = { fontWeight: '800' };

/** How big each kitchen card is, so one order fills the screen and six fit. */
function cardSize(n) {
  if (n <= 1) return { w: '92vw', h: '72vh', number: '13vh', where: '7vh', item: '7vh', lines: 5 };
  if (n === 2) return { w: '46vw', h: '72vh', number: '10vh', where: '5vh', item: '5.4vh', lines: 7 };
  if (n === 3) return { w: '30.6vw', h: '72vh', number: '8vh', where: '4.4vh', item: '5vh', lines: 8 };
  return { w: '30.6vw', h: '36vh', number: '6.4vh', where: '3.8vh', item: '4vh', lines: 4 };
}

const header = {
  type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '10vh', alignItems: 'center',
  items: [
    text('${payload.screen.title}', '5vh', LIME, { fontWeight: '700', grow: 1, shrink: 1 }),
    text('${payload.screen.venue}', '4vh', GREY, { textAlign: 'right', maxWidth: '40vw' }),
  ],
};
const footer = {
  type: 'Container', when: WIDE, width: '92vw', height: '8vh', justifyContent: 'center',
  items: [text('${payload.screen.hint}', '3.4vh', GREY)],
};
/** One centred column: nothing to list yet, or a round Echo. */
const middle = (when) => ({
  type: 'Container', when, width: '92vw', height: '${viewport.shape == \'round\' ? \'88vh\' : \'72vh\'}', alignItems: 'center', justifyContent: 'center',
  items: [
    text('${payload.screen.title}', '6vh', LIME, { when: ROUND, textAlign: 'center' }),
    text('${payload.screen.line1}', '11vh', WHITE, { ...bold, textAlign: 'center', maxLines: 2, width: '80vw' }),
    text('${payload.screen.line2}', '6vh', GREY, { textAlign: 'center', maxLines: 3, width: '80vw', paddingTop: '2vh' }),
  ],
});

function kitchenBody(screen) {
  const n = (screen.cards || []).length;
  if (!n) return [middle(true)];
  const s = cardSize(n);
  return [middle(ROUND), {
    type: 'Container', when: WIDE, direction: 'row', wrap: 'wrap', width: '92vw', height: '72vh', data: '${payload.screen.cards}',
    items: [{
      type: 'Container', width: s.w, height: s.h, paddingRight: '1.2vw', paddingBottom: '2vh',
      items: [{
        type: 'Frame', width: '100%', height: '100%', backgroundColor: CARD, borderRadius: '10dp', borderWidth: '3dp', borderColor: '${data.colour}',
        items: [{
          type: 'Container', width: '100%', height: '100%', paddingLeft: '1.6vw', paddingRight: '1.6vw', paddingTop: '1vh',
          items: [
            {
              type: 'Container', direction: 'row', width: '100%', alignItems: 'center',
              items: [
                text('${data.badge}', s.number, '${data.colour}', bold),
                text('${data.when}', s.where, GREY, { grow: 1, shrink: 1, textAlign: 'right' }),
              ],
            },
            text('${data.where}', s.where, WHITE, { fontWeight: '700', when: '${data.where != \'\'}' }),
            text('${data.items}', s.item, WHITE, { maxLines: s.lines, shrink: 1, paddingTop: '0.6vh' }),
          ],
        }],
      }],
    }],
  }];
}

function customerBody(screen) {
  if (!(screen.ready || []).length && !(screen.making || []).length) return [middle(true)];
  const column = (title, list, width, colour, size) => ({
    type: 'Container', width, height: '72vh', paddingRight: '2vw',
    items: [
      text(title, '5vh', colour, { fontWeight: '700' }),
      {
        type: 'Container', direction: 'row', wrap: 'wrap', width: '100%', height: '62vh', data: list,
        items: [{ type: 'Container', width: '50%', items: [text('${data}', size, colour, bold)] }],
      },
    ],
  });
  return [middle(ROUND), {
    type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '72vh', paddingTop: '1vh',
    items: [
      column('Please collect', '${payload.screen.ready}', '54vw', LIME, '18vh'),
      column('Being made', '${payload.screen.making}', '38vw', WHITE, '11vh'),
    ],
  }];
}

function playingBody(screen) {
  if (!/^https:/.test(screen.image || '')) return [middle(true)];
  return [middle(ROUND), {
    type: 'Container', when: WIDE, direction: 'row', width: '92vw', height: '72vh', alignItems: 'center',
    items: [
      { type: 'Image', source: '${payload.screen.image}', width: '62vh', height: '62vh', scale: 'best-fit' },
      {
        type: 'Container', grow: 1, shrink: 1, paddingLeft: '4vw',
        items: [
          text('${payload.screen.line1}', '9vh', WHITE, { ...bold, maxLines: 3 }),
          text('${payload.screen.line2}', '6vh', GREY, { maxLines: 2, paddingTop: '2vh' }),
          text('${payload.screen.on}', '4vh', LIME, { paddingTop: '3vh' }),
        ],
      },
    ],
  }];
}

/** Numbered steps, or things to say. */
const stepsBody = () => [{
  type: 'Container', width: '92vw', height: '${viewport.shape == \'round\' ? \'88vh\' : \'72vh\'}', justifyContent: 'center', data: '${payload.screen.steps}',
  items: [text('${data}', '${viewport.shape == \'round\' ? \'5vh\' : \'6vh\'}', WHITE, { maxLines: 2, paddingBottom: '2.4vh', textAlign: '${viewport.shape == \'round\' ? \'center\' : \'left\'}' })],
}];

/** Which screen is this Echo? One big button each; saying it works too. */
const chooseBody = () => [{
  type: 'Container', width: '92vw', height: '${viewport.shape == \'round\' ? \'88vh\' : \'72vh\'}', justifyContent: 'center', alignItems: '${viewport.shape == \'round\' ? \'center\' : \'start\'}', data: '${payload.screen.choices}',
  items: [{
    type: 'TouchWrapper', width: '${viewport.shape == \'round\' ? \'72vw\' : \'92vw\'}', height: '20vh', paddingBottom: '3vh',
    accessibilityLabel: '${data.label}',
    onPress: [{ type: 'SendEvent', arguments: ['choose', '${data.role}'] }],
    items: [{
      type: 'Frame', width: '100%', height: '17vh', borderRadius: '3vh', backgroundColor: LIME,
      items: [{ type: 'Container', width: '100%', height: '100%', justifyContent: 'center', items: [text('${data.label}', '7vh', GROUND, { ...bold, textAlign: 'center' })] }],
    }],
  }],
}];

const BODIES = { kitchen: kitchenBody, customer: customerBody, nowplaying: playingBody, steps: stepsBody, choose: chooseBody };

function screenDocument({ role, screen, refreshMs = 0, idleMs, maxVersion }) {
  return {
    type: 'APL',
    version: aplVersion(maxVersion),
    theme: 'dark',
    settings: { idleTimeout: idleMs },
    onMount: refreshMs ? [{
      type: 'Sequential',
      repeatCount: Math.floor(idleMs / refreshMs),
      commands: [{ type: 'Idle', delay: refreshMs }, { type: 'SendEvent', arguments: ['refresh'] }],
    }] : [],
    mainTemplate: {
      parameters: ['payload'],
      items: [{
        type: 'Frame', width: '100vw', height: '100vh', backgroundColor: GROUND,
        items: [{
          type: 'Container', width: '100vw', height: '100vh', paddingLeft: '4vw', paddingTop: '${viewport.shape == \'round\' ? \'6vh\' : \'4vh\'}',
          items: [header, ...(BODIES[role] || BODIES.nowplaying)(screen), footer],
        }],
      }],
    },
  };
}

module.exports = { screenDocument, aplVersion, AMBER, LIME };
