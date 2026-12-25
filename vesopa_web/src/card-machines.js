'use strict';

/**
 * The card-machine compatibility pages (owner, 2026-12-01: "Add keywords like
 * dojo compatible pos and other compatible pages Teya or others and update the
 * sitemap"): /card-machines and one page per provider, each written for the
 * words people search ("Dojo compatible EPOS", "EPOS that works with Teya").
 * Only what Vesopa EPOS does today is claimed: the site's home page and
 * features already say it drives Dojo, Teya and Barclaycard machines from the
 * pay screen, chosen per till in the back office.
 */
const COMMON = [
  'The total goes from the till to the card machine: nobody types the amount twice',
  'Tips, split bills and refunds to the customer\'s card, from the pay screen',
  'Contactless, Apple Pay and Google Pay on the machine',
  'Choose the card machine per till in the back office; mix providers across tills',
  'Every card payment lands on the bill, in the end-of-day report and the back office',
  'The till keeps trading when the broadband drops, and syncs when it is back',
];

const PROVIDERS = {
  dojo: {
    slug: 'dojo-compatible-epos',
    name: 'Dojo',
    title: 'Dojo compatible EPOS and POS system | Vesopa EPOS',
    description: 'Vesopa EPOS is a Dojo compatible EPOS and POS system for UK pubs, clubs, cafés and restaurants: the till sends the amount to your Dojo card machine, with tips, split bills, cashback and refunds.',
    h1: 'Dojo compatible EPOS',
    lede: 'Vesopa EPOS works with Dojo card machines. Ring up the round, press Card, and the amount appears on your Dojo terminal: no keying it in twice, no mistakes at the end of the night.',
    extras: [
      'Cashback through the Dojo machine, recorded on the bill',
      'Tap to Pay on an Android phone with the Vesopa Go app, for tables and the garden',
      'Built-in check screen that shows whether the Dojo machine is connected',
    ],
    keywords: ['Dojo compatible POS', 'Dojo compatible EPOS', 'EPOS that works with Dojo', 'Dojo card machine till system', 'Dojo integrated POS UK'],
    faq: [
      ['Does Vesopa EPOS work with Dojo card machines?', 'Yes. Vesopa EPOS sends the amount from the till straight to your Dojo card machine, takes tips and split payments, gives cashback and refunds to the card, and records every payment on the bill and in the back office.'],
      ['Do I need a new Dojo account?', 'No. You keep your own Dojo merchant account and your own rates; Vesopa connects the till to it.'],
      ['Can I use Dojo and another provider at the same time?', 'Yes. The card machine is chosen per till in the back office, so one venue can use Dojo on one till and Teya or Barclaycard on another.'],
    ],
  },
  teya: {
    slug: 'teya-compatible-epos',
    name: 'Teya',
    title: 'Teya compatible EPOS and POS system | Vesopa EPOS',
    description: 'Vesopa EPOS is a Teya compatible EPOS and POS system: the till sends the amount to your Teya card machine, with tips, split bills and refunds, on your own Teya account.',
    h1: 'Teya compatible EPOS',
    lede: 'Vesopa EPOS works with Teya card machines. The till sends the amount to your Teya terminal and gets the result back, so the bill closes itself and the takings add up.',
    extras: [
      'Connect your Teya store from the back office; the till picks it up',
      'Your own Teya account and rates: Vesopa never holds the money',
    ],
    keywords: ['Teya compatible POS', 'Teya compatible EPOS', 'EPOS that works with Teya', 'Teya card machine till system', 'Teya integrated POS UK'],
    faq: [
      ['Does Vesopa EPOS work with Teya card machines?', 'Yes. Vesopa EPOS sends the amount from the till to your Teya card machine and records the payment on the bill, in the end-of-day report and in the back office.'],
      ['Do I keep my Teya account?', 'Yes. You keep your own Teya merchant account and rates; Vesopa connects the till to it from the back office.'],
      ['Can I switch from Dojo to Teya later?', 'Yes. The card machine is a setting per till in the back office, so you can change provider without changing your till.'],
    ],
  },
  barclaycard: {
    slug: 'barclaycard-compatible-epos',
    name: 'Barclaycard',
    title: 'Barclaycard compatible EPOS and POS system | Vesopa EPOS',
    description: 'Vesopa EPOS is a Barclaycard compatible EPOS and POS system for UK venues: card payments through your Barclaycard merchant account, from the till and online.',
    h1: 'Barclaycard compatible EPOS',
    lede: 'Vesopa EPOS works with Barclaycard. Take card payments at the till on your own Barclaycard merchant account, and online orders from your menu through Barclaycard Smartpay.',
    extras: [
      'Online menu and order-ahead payments through Barclaycard Smartpay',
      'Vesopa Software Ltd is an accredited Barclaycard payment partner',
    ],
    keywords: ['Barclaycard compatible POS', 'Barclaycard compatible EPOS', 'EPOS that works with Barclaycard', 'Barclaycard Smartpay EPOS', 'Barclaycard integrated till system'],
    faq: [
      ['Does Vesopa EPOS work with Barclaycard?', 'Yes. Vesopa EPOS takes card payments on your own Barclaycard merchant account at the till, and online orders from your menu through Barclaycard Smartpay.'],
      ['Is Vesopa an accredited Barclaycard partner?', 'Yes. Vesopa Software Ltd is an accredited Barclaycard payment partner.'],
      ['Can I use Barclaycard and Dojo together?', 'Yes. The card machine is chosen per till in the back office, so different tills can use different providers.'],
    ],
  },
};

const LIST = Object.values(PROVIDERS);
const bySlug = (slug) => LIST.find((p) => p.slug === slug) || null;

function faqLd(p) {
  return {
    '@context': 'https://schema.org',
    '@type': 'FAQPage',
    mainEntity: p.faq.map(([q, a]) => ({ '@type': 'Question', name: q, acceptedAnswer: { '@type': 'Answer', text: a } })),
  };
}

module.exports = { PROVIDERS, LIST, COMMON, bySlug, faqLd };
