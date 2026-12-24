// The Echo pages in the store pictures and film, as the live skill sends them:
// screenDocument() with example orders and music. Prints `const SCREENS = {...}`.
'use strict';

const { screenDocument } = require('../../../src/play_alexa_screens');

const venue = 'The Vesopa Kitchen';
const look = { own: false, accent: '#C6E24A', logo: null, motion: true };
const more = [{ label: 'Music', icon: 'music', send: ['x'] }, { label: 'Screens', icon: 'screens', send: ['x'] }];
const back = [{ label: 'Back', icon: 'back', send: ['show', 'home'] }];
const card = (id, where, items, when, colour = '#C6E24A') => ({ id, badge: `#${id}`, where, items, when, colour });
const orders = [
  card('12', 'Table 4', '2 Burger, Fries, Side salad, 2 Lemonade', '9 min', '#F5B301'),
  card('13', 'Takeaway', 'Toastie, Tomato soup, Flat white', '4 min'),
  card('14', 'Table 9', '2 Fish and chips, Mushy peas, Sticky toffee pudding', '2 min'),
  card('15', 'Bar', 'Nachos, Olives', 'now'),
];
const hint = 'Swipe an order right when it\'s ready, or say "order 12 is ready"';
const kitchen = (cards, extra) => ({ title: `Orders · ${cards.length} live`, venue, look, hint, cards, nav: more, line1: '', line2: '', ...extra });
const song = { title: 'Now playing', venue, look, hint: '', liked: 't1', line1: 'Late Service', line2: 'The Night Kitchen', image: 'https://cover', controls: true, playing: true, volume: 40, track: 't1', duration: 200000, progress: 50000, nav: [{ label: 'Playlists', icon: 'playlists', send: ['x'] }, { label: 'Up next', icon: 'queue', send: ['x'] }, { label: 'Orders', icon: 'orders', send: ['x'] }, { label: 'Screens', icon: 'screens', send: ['x'] }] };
const speakers = (on) => ({ title: 'Speakers', venue, look, hint: '', volume: 40, nav: back, tiles: [['Whole venue', 'speakers'], ['Bar', 'speaker'], ['Terrace', 'speaker'], ['Function room TV', 'screens'], ['Kitchen till', 'computer']].map(([name, icon]) => ({ name, icon, active: name === on, send: ['x'] })) });
const collect = (ready, making) => ({ title: 'Ready for collection', venue, look, hint: 'We will show your number here when your order is ready', ready, making, line1: '', line2: '' });

const PAGES = {
  opening: ['kitchen', kitchen(orders.slice(0, 3)), true],
  orders4: ['kitchen', kitchen(orders)],
  orders3: ['kitchen', kitchen(orders.slice(0, 3))],
  after: ['kitchen', kitchen(orders.slice(1), { nav: [{ label: 'Undo #12', icon: 'undo', text: '#12', send: ['x'], main: true }, ...more] })],
  order: ['order', { title: '#12  Table 4', venue: '9 min', look, hint: '', id: '12', lines: ['2 x Burger', 'Fries', 'Side salad'], nav: back }],
  collect1: ['customer', collect(['38', '41'], ['42', '43', '44', '45'])],
  collect2: ['customer', collect(['38', '41', '42'], ['43', '44', '45'])],
  song: ['nowplaying', { ...song, output: 'Bar' }],
  songAll: ['nowplaying', { ...song, output: 'Whole venue' }],
  speakers: ['tiles', speakers('Bar')],
  own: ['kitchen', { ...kitchen(orders.slice(0, 3).map((c) => ({ ...c, colour: c.id === '12' ? '#F5B301' : '#7CC4FF' }))), look: { own: true, accent: '#7CC4FF', logo: 'https://logo', motion: true }, venue: 'Harbour Bistro' }],
};
PAGES.choose = ['choose', { title: 'What should this Echo show?', venue: '', look, hint: '', nav: back, choices: [{ role: 'kitchen', label: 'Kitchen Display', icon: 'orders' }, { role: 'customer', label: 'Customer Display', icon: 'customers' }, { role: 'nowplaying', label: 'Now playing', icon: 'music' }] }];
const out = {};
for (const [name, [role, screen, opened]] of Object.entries(PAGES)) {
  out[name] = { doc: screenDocument({ role, screen, refreshMs: 0, idleMs: 600000, opened: Boolean(opened) }), data: { screen } };
}
process.stdout.write(`const SCREENS = ${JSON.stringify(out)};\n`);
