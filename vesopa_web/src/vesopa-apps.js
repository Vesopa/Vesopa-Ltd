'use strict';

/**
 * Vesopa's own applications, for the hardware pages (owner, 2026-12-01: "On each
 * product add the software and links of stores of Vesopa applications ... selected
 * product shows that selected products applications").
 *
 * Each product page shows the apps that run on that product first (FOR_PRODUCT,
 * the owner's match), with what the app does on it, then every Vesopa app.
 * Windows apps link to their Microsoft Store listing (the same links as
 * /download); the Back Office is on the web; Vesopa Go links to go.vesopa.com
 * until it is public on Google Play and the App Store. Vesopa apps only: no
 * club or venue apps (owner's choice).
 */
const APPS = {
  epos: {
    name: 'Vesopa EPOS', what: 'The till: tables, tabs, split bills, card payments and receipts.',
    platform: 'Windows', link: 'https://apps.microsoft.com/detail/9PDMNJXNFZCW', store: 'microsoft', shot: '/assets/app/store/epos-1.jpg',
  },
  display: {
    name: 'Vesopa Customer Display', what: 'The second screen: the bill as it is rung up, then your adverts.',
    platform: 'Windows', link: 'https://apps.microsoft.com/detail/9P8JCLQ5M3SQ', store: 'microsoft', shot: '/assets/app/store/display-1.jpg',
  },
  kitchen: {
    name: 'Vesopa Kitchen', what: 'Tickets from every till, timed, bumped when done.',
    platform: 'Windows', link: 'https://apps.microsoft.com/detail/9P29NN3R5PGS', store: 'microsoft', shot: '/assets/app/store/kitchen-1.jpg',
  },
  express: {
    name: 'Vesopa Express', what: 'Self-order kiosk: the menu in pictures, pay at the screen.',
    platform: 'Windows', link: 'https://apps.microsoft.com/detail/9N5W5VLP2948', store: 'microsoft', shot: '/assets/app/store/express-1.jpg',
  },
  loyalty: {
    name: 'Vesopa Loyalty', what: 'Your own loyalty app: points, rewards and members at the till.',
    platform: 'Windows', link: 'https://apps.microsoft.com/detail/9N6VWPJ25VPH', store: 'microsoft', shot: '/assets/app/store/loyalty-1.jpg',
  },
  backoffice: {
    name: 'Vesopa Back Office', what: 'Products, prices, staff and reports for every till and screen.',
    platform: 'Web browser', link: 'https://backoffice.vesopaepos.com', store: 'web', shot: '/assets/v2/backoffice.jpg',
  },
  go: {
    name: 'Vesopa Go', what: 'Take orders and payments at the table on a phone or tablet.',
    platform: 'Android and iPhone', link: 'https://go.vesopa.com', store: 'web', shot: null,
  },
};

/** What each app does on this product (the owner's match, 2026-12-01). */
const FOR_PRODUCT = {
  WING: [['epos', 'Runs the till on the main screen'], ['display', 'Shows the bill on the optional customer screen'], ['backoffice', 'Set up menus, prices and staff from any browser'], ['loyalty', 'Members collect and spend points at this till']],
  'WING-PLUS': [['epos', 'Runs the till on the main screen'], ['display', 'Shows the bill on the optional customer screen'], ['backoffice', 'Set up menus, prices and staff from any browser'], ['loyalty', 'Members collect and spend points at this till']],
  'KDS-2150': [['kitchen', 'Shows every order the tills and kiosks send, with timers']],
  'AIO-1521': [['express', 'Customers order and pay on the screen; tickets go to the kitchen']],
  'CP-80303': [['epos', 'Prints receipts with your logo and opens the cash drawer'], ['kitchen', 'Prints kitchen and bar tickets']],
  'CP-80310': [['epos', 'Prints orders to the kitchen and bar as they are rung up'], ['kitchen', 'Prints a paper copy beside the kitchen screen']],
  'BS-A727': [['epos', 'Scans products, vouchers, gift cards and loyalty passes onto the bill'], ['kitchen', 'Works with the till that sends the orders']],
};

const ORDER = ['epos', 'kitchen', 'display', 'express', 'loyalty', 'backoffice', 'go'];

function forProduct(sku) {
  return (FOR_PRODUCT[sku] || []).map(([key, use]) => ({ key, use, ...APPS[key] }));
}

function all() {
  return ORDER.map((key) => ({ key, ...APPS[key] }));
}

module.exports = { APPS, FOR_PRODUCT, forProduct, all };
