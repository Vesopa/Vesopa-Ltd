// The Echo screens in the home page's films, as the live skill sends them:
// screenDocument() with example orders, bills and songs, as JSON for make.py.
'use strict';

const { screenDocument } = require('../../src/play_alexa_screens');

const venue = 'The Vesopa Kitchen';
const look = { own: false, accent: '#C6E24A', logo: null, motion: true };
const nav = (...names) => names.map(([label, icon]) => ({ label, icon, send: ['x'] }));
const card = (id, where, items, when, colour = '#C6E24A') => ({ id, badge: `#${id}`, where, items, when, colour });
const o12 = card('12', 'Table 4', '2 Cawl, Bread roll, Side salad', '9 min', '#F5B301');
const o13 = card('13', 'Takeaway', 'Toastie, Tomato soup, Flat white', '4 min');
const o14 = card('14', 'Table 9', '2 Leek pie, Chips, Mushy peas', '2 min');
const o15 = card('15', 'Bar', 'Nachos, Olives', 'now');
const kitchen = (cards) => ['kitchen', { title: `Orders · ${cards.length} live`, venue, look, hint: 'Swipe an order right when it\'s ready, or say "order 12 is ready"', cards, nav: nav(['Music', 'music'], ['Screens', 'screens']), line1: '', line2: '' }];

const LINES = [['2 x Flat white', '£6.40'], ['Oat milk', '', true], ['Cawl', '£7.50'], ['Welsh cakes', '£3.80']].map(([name, price, more = false]) => ({ name, price, more }));
const bill = (n, total, paid = false) => ['customer', { title: paid ? 'Thank you' : 'Your order', venue, look, hint: '', ready: [], making: [], line1: '', line2: '', bill: { label: paid ? 'Paid' : 'Total', total, paid, change: null, saved: null, lines: LINES.slice(0, n) } }];
const collect = (ready, making) => ['customer', { title: 'Ready for collection', venue, look, hint: 'We will show your number here when your order is ready', ready, making, line1: '', line2: '' }];

const song = (line1, line2, track, image, duration) => ['nowplaying', { title: 'Now playing', venue, look, hint: '', liked: 't1', line1, line2, image, controls: true, playing: true, volume: 40, track, duration, progress: 50000, output: 'Bar', nav: nav(['Playlists', 'playlists'], ['Up next', 'queue'], ['Orders', 'orders'], ['Screens', 'screens']) }];

const PAGES = {
  bill2: bill(2, '£6.40'), bill3: bill(3, '£13.90'), bill4: bill(4, '£17.70'), paid: bill(4, '£17.70', true),
  numbers: collect(['38', '41'], ['42', '43', '44', '45']), numbers42: collect(['38', '41', '42'], ['43', '44', '45']),
  three: kitchen([o12, o13, o14]), four: kitchen([o12, o13, o14, o15]), rushed: kitchen([o12, { ...o15, colour: '#F5B301' }, o13, o14]),
  songA: song('Late Service', 'The Night Kitchen', 't1', 'https://cover', 200000), songB: song('Slow Sunday', 'The Night Kitchen', 't2', 'https://cover2', 184000),
};
const out = {};
for (const [name, [role, screen]] of Object.entries(PAGES)) out[name] = { doc: screenDocument({ role, screen, refreshMs: 0, idleMs: 600000, opened: false }), data: { screen } };
process.stdout.write(JSON.stringify(out));
