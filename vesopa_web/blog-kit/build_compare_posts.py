"""The two comparison posts of 24 December 2026 (owner: "create a blog comparing Vesopa
EPOS with the other providers in UK and compare the Tap to Pay feature of Vesopa Go with
others i.e. Teya ... highlight the features in a table and also do the constructive
criticism"). Writes blog-kit/compare-posts.json, which publish.js reads.

Every price and claim about another company was read on that company's own UK pages on
24 December 2026 and is linked under "Where the figures come from". Before changing one,
read the page again and move the date. Dojo's site does not answer programs, so its
figures were read from its pages as a search engine shows them.
"""
import json, pathlib
from PIL import Image
H = pathlib.Path(__file__).resolve().parent; U = '/uploads/'
def fig(n, alt, cap):
    w, h = Image.open(H / f'img/blog-{n}.jpg').size
    return f'<figure><img src="{U}blog-{n}.jpg" width="{w}" height="{h}" alt="{alt}"><figcaption>{cap}</figcaption></figure>'
def a(u, t): return f'<a href="{u}"' + (' target="_blank" rel="noopener noreferrer"' if u.startswith('http') else '') + f'>{t}</a>'
def ul(*x): return '<ul>' + ''.join(f'<li>{i}</li>' for i in x) + '</ul>'
def table(head, *rows, ours=None):
    """ours: the number of Vesopa's own column, tinted lime (or its row, with 'row')."""
    tint = ' style="background-color: rgba(165, 199, 21, 0.13)"'
    cell = lambda t, r, c, v: f'<{t}{tint if (ours == c or (ours == "row" and r == 0)) else ""}>{v}</{t}>'
    out = '<table><thead><tr>' + ''.join(cell('th', None, c, v) for c, v in enumerate(head)) + '</tr></thead><tbody>'
    for r, row in enumerate(rows):
        out += '<tr>' + ''.join(cell('th' if c == 0 else 'td', r, c, v) for c, v in enumerate(row)) + '</tr>'
    return out + '</tbody></table>'

TEYA_T = 'https://www.teya.com/en-gb/tap-to-pay-on-iphone'; TEYA_A = 'https://www.teya.com/tap-to-pay-android'; TEYA_P = 'https://www.teya.com/en-gb/pricing'; TEYA_M = 'https://www.teya.com/en-gb/card-machines'
DOJO_P = 'https://dojo.tech/pricing/'; DOJO_M = 'https://dojo.tech/products/dojo-go-max/'; DOJO_T = 'https://support.dojo.tech/support/s/article/Tap-to-Pay-on-iPhone-UK?language=en_GB'; DOJO_A = 'https://dojo.tech/card-machine/accept-card-payments/'
STR = 'https://stripe.com/gb/terminal'; STR_T = 'https://docs.stripe.com/terminal/payments/setup-reader/tap-to-pay'; STR_N = 'https://docs.stripe.com/no-code/in-person'; STR_S = 'https://docs.stripe.com/terminal/payments/setup-reader/stripe-reader-s700-s710'

tap = dict(
 slug='tap-to-pay-compared-vesopa-go-teya-dojo-stripe',
 title='Tap to Pay Compared: Vesopa Go, Teya, Dojo and Stripe',
 excerpt='What each app does, what it costs, which phones it needs and where it falls short, ours included. Plus the Teya, Dojo and Stripe card machines side by side.',
 cover_url=U + 'blog-tap-compared-cover.jpg',
 tags='Tap to Pay, Vesopa Go, Teya, Dojo, Stripe, card machines',
 seo_title='Tap to Pay UK Compared: Vesopa Go, Teya, Dojo, Stripe',
 seo_description='Tap to Pay on a phone compared for UK businesses: Vesopa Go, Teya, Dojo and Stripe. Fees, phones, limits, card machines, and the weak points of each.',
 body='\n'.join([
 '<p>Tap to Pay turns a phone into a card machine. The customer holds a contactless card, a phone or a watch to yours, and that is the payment made.</p>',
 '<p>We make <strong>Vesopa Go</strong>, and Vesopa also works with Teya, Dojo and Stripe. So we are not neutral, but we do know all four. Here is what each one is good at and what could be better, starting with the short answer.</p>',
 '<h2>The short answer</h2>',
 ul('<strong>You only need to take a card:</strong> use the free app from Teya, Dojo or Stripe. It costs less than ours.',
    '<strong>The phone has to be the till as well:</strong> that is what Vesopa Go is for. The order, the table, the kitchen and the payment are in one app.',
    '<strong>You have a busy counter:</strong> get a card machine, and keep Tap to Pay for the garden and the queue.'),
 '<h2>Tap to Pay, side by side</h2>',
 table(['', 'Vesopa Go', 'Teya app', 'Dojo app', 'Stripe Dashboard app'],
  ['What it does', 'Runs the whole till: orders, tables, kitchen tickets, split bills and the payment', 'Takes a payment for the amount you type', 'Takes a payment for the amount you type', 'Takes a payment for the amount you type'],
  ['Monthly price', '£29, after 14 days free', 'None for Tap to Pay', 'None for Tap to Pay', 'None'],
  ['Card fee', 'Set on your own Stripe account. Ask us before you start', 'Same as a Teya machine: 1.59% on the Start plan', 'Your usual Dojo rate: 1.2% under £100,000 a year', '1.4% + 10p for UK and EEA cards, plus 10p for each Tap to Pay'],
  ['Android', 'Yes, once switched on for your venue', 'Yes, Android 12 or later. No American Express', 'Yes, says Dojo’s website', 'Yes, Android 13 or later'],
  ['iPhone', 'Not yet: in testing, waiting for Apple', 'Yes, iPhone XR or later with iOS 18.6', 'Yes, iPhone XS or later', 'Yes, iPhone XS or later'],
  ['What it records', 'The items, the table and the staff member', 'The amount', 'The amount', 'The amount'], ours=1),
 '<p>Over £100, the customer types their card PIN on your phone. Apple Pay and Google Pay normally skip that step.</p>',
 '<h2>What one sale costs</h2>',
 '<p>Percentages are hard to picture, so here are the published starter rates on three sizes of sale, rounded to the penny.</p>',
 table(['Sale', 'Teya, 1.59%', 'Dojo, 1.2%', 'Stripe reader', 'Stripe Tap to Pay'],
  ['£3 coffee', '5p', '4p', '14p', '24p'], ['£20 round', '32p', '24p', '38p', '48p'], ['£60 meal', '95p', '72p', '94p', '£1.04']),
 '<p>Stripe’s fixed pence hardly show on a meal, but they take 8% of a coffee. These are UK consumer cards, without monthly charges.</p>',
 '<h2>Vesopa Go</h2>',
 fig('tap-compared-go', 'Three phones running Vesopa Go: ringing up drinks, the payment screen with Tap to Pay, and the paid screen', '1: ring up the order. 2: choose Tap to Pay. 3: print or email the receipt.'),
 '<p><strong>What it does well.</strong> Nobody types the amount twice. The sale comes off your stock, and lands in the same back office as your tills. If a card will not tap, the same screen offers your card machine, cash, a gift card or QR Pay.</p>',
 '<p><strong>What we need to do better.</strong></p>',
 ul('Tap to Pay on iPhone is not open to customers yet. It works on our test iPhones, and we are waiting for Apple to approve the release. Until then an iPhone uses your card machine or QR Pay.',
    'We do not publish a card rate for it, and we should. Ask us for yours in writing.',
    'It does not work on an iPad. Tap to Pay on iPhone needs an iPhone, whichever app you use.',
    'At £29 a month it is too much app if all you need is to take a card.'),
 '<h2>Teya</h2>',
 '<p><strong>What it does well.</strong> It is on iPhone and Android, with no contract or monthly fee for Tap to Pay. The phones it needs are written down clearly, and support is open 24 hours a day.</p>',
 '<p><strong>What could be better.</strong> Android phones cannot take American Express. Teya’s pricing page also lists a £29.99 fee for months with less than £2,500 in card sales, which a small or seasonal business needs to know first. Above £7,500 a month, rates are by quote.</p>',
 '<h2>Dojo</h2>',
 '<p><strong>What it does well.</strong> Tap to Pay costs nothing extra, and 1.2% for smaller businesses is easy to understand.</p>',
 '<p><strong>What could be better.</strong> Dojo’s help page says you cannot split a bill, take a tip or give cashback with Tap to Pay on iPhone. For a restaurant that matters, so keep a Dojo machine for tables.</p>',
 '<h2>Stripe</h2>',
 '<p><strong>What it does well.</strong> The prices are public, there is no monthly fee, and your online and in-person payments sit in one account.</p>',
 '<p><strong>What could be better.</strong> The fixed pence hurt small sales. Stripe also says some UK cards must be put into a machine, and are declined on a phone. Have a second way to pay ready.</p>',
 '<h2>The card machines</h2>',
 fig('tap-compared-machines', 'Drawings of three hand-held card machines: Teya Pro with a printer, Dojo Go Max, and Stripe Reader S700', 'Teya Pro, Dojo Go Max and Stripe Reader S700. These are our own drawings, not product photos.'),
 table(['Machine', 'To buy, plus VAT', 'Or monthly', 'Good for', 'Watch out for'],
  ['Teya Pro', '£139 offer, usually £239', 'From £10, through Teya’s sales team', 'Tables: 6.7″ screen, 14 hours, printer, 4G', 'Two ways to buy, priced differently'],
  ['Teya Go', '£109 offer, usually £149', 'As above', 'Carrying around: 5.5″ screen, 12 hours, 4G', 'No printer listed'],
  ['Teya Lite', '£89', 'As above', 'Small counters: 4″ screen, 12 hours', 'Digital receipts only'],
  ['Dojo Go Max', '£229, or £149 until 31 December 2026', '£25', 'Busy counters and tables: 6.5″ screen, 10 hours, printer, 4G', 'The offer is for new locations only'],
  ['Dojo Pocket', '£239', '£20', 'Taking orders and payments on one device', 'One of the dearest to buy'],
  ['Dojo Wired', '£179', '£15', 'A fixed counter', 'It stays on the counter'],
  ['Stripe S700', '£229', 'No rental', 'Your own till app: about 15 hours', 'No printer. Needs a till app to do its best'],
  ['Stripe S710', '£229', '£7 for mobile data', 'The S700, with a mobile signal', 'As the S700'],
  ['Stripe WisePad 3', '£49', 'No rental', 'The lowest price here', 'Needs a phone or tablet beside it']),
 '<p>Teya and Dojo offer a printer in the machine and Stripe does not, which matters if your customers want paper. All three could help by showing one full price: machine, rental, card fee and any minimum, on one page.</p>',
 '<h2>Which should you choose?</h2>',
 ul('<strong>Market stall or mobile trader:</strong> Teya or Dojo on your phone.',
    '<strong>Café or takeaway:</strong> a card machine linked to your till, so small sales stay cheap and nobody types amounts.',
    '<strong>Pub, club or restaurant:</strong> a till with machines at the bar, and Vesopa Go on Android phones for tables.',
    '<strong>Online shop with a counter:</strong> Stripe, for one set of payouts.'),
 f'<p>You do not have to choose between Vesopa and these companies. Vesopa EPOS is {a("/blog/vesopa-epos-certified-by-teya", "certified by Teya")} and {a("/blog/vesopa-epos-passes-dojo-accreditation-pay-at-counter", "accredited by Dojo")}, and {a("/blog/stripe-joins-dojo-and-teya-on-vesopa-epos", "works with Stripe")}. You keep your own account and your own rate. Before you buy a machine, ask us to check the model.</p>',
 f'<p>{a("https://go.vesopa.com/", "Try Vesopa Go free for 14 days")}, see {a("/card-machines", "how card machines work with our till")}, or read {a("/blog/vesopa-epos-compared-square-sumup-epos-now-lightspeed", "how Vesopa EPOS compares with Square, SumUp, Epos Now and Lightspeed")}.</p>',
 '<h2>Where the figures come from</h2>',
 '<p>We read these pages on 24 December 2026. Prices change, so check before you sign. If we have something wrong, tell us at <a href="mailto:info@vesopa.com">info@vesopa.com</a> and we will correct it.</p>',
 ul(f'Teya: {a(TEYA_T, "Tap to Pay on iPhone")}, {a(TEYA_A, "Tap to Pay on Android")}, {a(TEYA_P, "pricing")}, {a(TEYA_M, "card machines")}',
    f'Dojo: {a(DOJO_P, "pricing")}, {a(DOJO_M, "Go Max")}, {a(DOJO_T, "Tap to Pay on iPhone")}, {a(DOJO_A, "card payments")}',
    f'Stripe: {a(STR, "Terminal pricing")}, {a(STR_T, "Tap to Pay")}, {a(STR_N, "the Dashboard app")}, {a(STR_S, "S700 and S710")}'),
 '<p>Teya, Dojo and Stripe are trade marks of their owners. Tap to Pay on iPhone is a trade mark of Apple Inc.</p>',
 ]))

SQ = 'https://squareup.com/gb/en/point-of-sale/restaurants/pricing'; SQ_O = 'https://squareup.com/help/gb/en/article/7777-process-card-payments-with-offline-mode'; SQ_K = 'https://squareup.com/gb/en/point-of-sale/restaurants/kitchen-display-system'
SU = 'https://www.sumup.com/en-gb/pricing/'; SU_K = 'https://www.sumup.com/en-gb/sumup-kds/'; SU_P = 'https://www.sumup.com/en-gb/point-of-sale-overview/pos-pro/pricing/'
EN = 'https://www.eposnow.com/uk/pricing/'; EN_O = 'https://support.eposnow.com/s/article/Epos-Now-Payments-Offline-Payments?language=en_US'
LS = 'https://www.lightspeedhq.com/uk/pos/restaurant/pricing/'; LS_R = 'https://www.lightspeedhq.com/uk/pos/restaurant/'

epos = dict(
 slug='vesopa-epos-compared-square-sumup-epos-now-lightspeed',
 title='Vesopa EPOS Compared with Square, SumUp, Epos Now and Lightspeed',
 excerpt='Five till systems for UK pubs, clubs, cafés and restaurants: prices, card fees, kitchen screens and what happens when the internet drops. Including where the others beat us.',
 cover_url=U + 'blog-epos-compared-cover.jpg',
 tags='Vesopa EPOS, EPOS comparison, Square, SumUp, Epos Now, Lightspeed, card payments',
 seo_title='EPOS Systems UK Compared: Vesopa, Square, SumUp, Epos Now',
 seo_description='Vesopa EPOS compared with Square, SumUp, Epos Now and Lightspeed for UK hospitality: monthly price, card fees, offline working, kitchen screens and contracts.',
 body='\n'.join([
 '<p>Choosing a till is hard because every company compares itself with the others and always wins. We make Vesopa EPOS, so you should read this with that in mind. But the prices below come from each company’s own pages, and we say where another system would suit you better than ours.</p>',
 '<h2>The short answer</h2>',
 ul('<strong>Just starting, with little to spend:</strong> Square or SumUp. Both have a plan with no monthly fee.',
    '<strong>One company for the till and the cards:</strong> Epos Now or Square.',
    '<strong>A larger restaurant with detailed stock and menus:</strong> look at Lightspeed.',
    '<strong>A pub, club or café that wants to choose its own card company:</strong> Vesopa EPOS.'),
 '<h2>What they cost</h2>',
 table(['System', 'Software, a month', 'Card fee in person', 'Contract'],
  ['Vesopa EPOS', '£85 rolling, £70 on 12 months or £60 on 24 months, for one till', 'Your own rate with Dojo, Teya, Barclaycard or Stripe', '1, 3, 12 or 24 months, with 30 days’ money back'],
  ['Square for Restaurants', '£0, or £69 a location for Plus', '1.75% for UK cards, 3.25% for others', 'Cancel at any time'],
  ['SumUp', '£0, or £39 for POS Plus', '1.69%, or 0.99% on most UK cards with Payments Plus at £19 a month', 'None, or 12 months on Payments Plus'],
  ['Epos Now', '£58 with a till, after £299 up front, or £25 on your own device', '1.2% on Visa and Mastercard', '12-month plan with the till'],
  ['Lightspeed Restaurant', 'From £79 for the first terminal', 'By quote', 'Not on its price page, so ask'], ours='row'),
 '<h2>What you get</h2>',
 table(['', 'Vesopa EPOS', 'Square', 'SumUp', 'Epos Now', 'Lightspeed'],
  ['Choose your card company', 'Yes: Dojo, Teya, Barclaycard or Stripe, till by till', 'No: Square takes the cards', 'No: SumUp takes the cards', 'These prices are with Epos Now Payments', 'Has its own payments; ask about others'],
  ['When the internet drops', 'Tills, kitchen screens and displays carry on together. The card machine needs its own signal', 'Takes card payments for up to 24 hours, but not a tap with a physical card', 'Offline mode listed with POS Pro', 'The card machine keeps up to 10 payments of £20 to send later', 'The till carries on, and sends its sales later'],
  ['Kitchen screens', '£15 a month for the venue, as many as you need', 'Included with Plus, as many as you need, or £15 a month each on the free plan', 'From £15 a month for each screen', 'From £19 a month', 'An extra on the Basic plan'],
  ['Support', 'Monday to Friday, 9 to 5, and an emergency line', 'Monday to Friday, 9 to 5, or 24/7 on Plus', 'In the app, or 24/7 on a paid plan', 'Included in the till plan', '24/7 chat and phone'], ours=1),
 '<h2>A worked example</h2>',
 '<p>Take a café with one till and one kitchen screen, taking £8,000 a month on UK cards.</p>',
 table(['System', 'Software and kitchen screen', 'Card fees', 'Each month', 'To buy first'],
  ['Vesopa EPOS, 12-month plan, with a Dojo Wired machine', '£85, plus £15 for the machine', '£96 at 1.2%', '£196', 'A Windows till: ours start at £599'],
  ['Square Plus', '£69', '£140', '£209', 'An iPad and a £19 reader, or a £699 Register'],
  ['SumUp POS Plus with Payments Plus', '£73', '£79', '£152', 'A tablet and a card reader'],
  ['Epos Now counter bundle', '£77', '£96', '£173', '£299, with the till'], ours='row'),
 '<p>So on price alone, SumUp wins this one and we do not. Our card fee depends on the rate you agree, and a busier venue can usually get a lower one. Lightspeed is not in the table because its card rate is by quote. Prices leave out VAT where the company says so.</p>',
 '<h2>Where Vesopa EPOS does well</h2>',
 fig('epos-compared-system', 'A Vesopa till, a kitchen screen, a phone with the payment screen and a receipt printer', 'One system: the till, the kitchen screen, a phone with Vesopa Go and the printer.'),
 ul(f'<strong>Your card company is your choice.</strong> If a rate goes up, change the {a("/card-machines", "card machine")} and keep the till.',
    f'<strong>It is built for clubs as well as cafés.</strong> {a("/blog/club-memberships-in-vesopa-epos", "Memberships")}, {a("/blog/sell-event-tickets-online-with-vesopa-epos", "event tickets")} and {a("/blog/member-cards-in-google-wallet", "cards in a member’s phone")} are part of the till.',
    f'<strong>Your devices talk to each other in the building.</strong> {a("/blog/vesopa-epos-keeps-working-without-internet", "Orders still reach the kitchen")} with the internet off.',
    f'<strong>It speaks Welsh.</strong> So do the {a("/blog/vesopa-in-welsh", "kitchen screen, the kiosk and the back office")}.'),
 '<h2>Where we need to do better</h2>',
 ul('<strong>We have no free plan.</strong> For a stall or a very small shop, Square and SumUp are better value.',
    '<strong>You deal with two companies:</strong> us for the till, and your card company for payments. It gives you a choice, but it is one more phone number.',
    '<strong>Our main till needs Windows.</strong> If you want everything on an iPad you already own, Square is quicker to start.',
    '<strong>We are newer and smaller.</strong> The others have more users, more ready-made links to other software, and most have longer support hours.'),
 '<h2>What the others could do better</h2>',
 ul('<strong>Square:</strong> 1.75% adds up as you grow, and you cannot move to a cheaper card company and keep the till. The free plan leaves out course management.',
    '<strong>SumUp:</strong> the lower rates need a 12 or 24 month commitment, and its own pages show different prices for the till and the kitchen screen. One clear price list would help.',
    '<strong>Epos Now:</strong> the £299 till comes with a 12-month subscription, so look at the whole first year: £995 before card fees.',
    '<strong>Lightspeed:</strong> there is a lot in it, but no published UK card rate, and many features are extras on the Basic plan. Ask for the full price in writing.'),
 '<h2>Five questions to ask any till company</h2>',
 '<ol><li>What will I pay in the first year, with VAT, for everything I need?</li><li>Can I change my card company and keep the till?</li><li>What still works when the internet is down?</li><li>What happens if I want to leave?</li><li>Who answers the phone on a Saturday night?</li></ol>',
 f'<p>Ask us the same five. You can {a("/trial", "try Vesopa EPOS free for 14 days")}, look at {a("/pricing", "our prices")}, or read {a("/blog/tap-to-pay-compared-vesopa-go-teya-dojo-stripe", "how Tap to Pay on Vesopa Go compares with Teya, Dojo and Stripe")}.</p>',
 '<h2>Where the figures come from</h2>',
 '<p>We read these pages on 24 December 2026. Prices change, so check before you sign. If we have something wrong, tell us at <a href="mailto:info@vesopa.com">info@vesopa.com</a> and we will correct it.</p>',
 ul(f'Square: {a(SQ, "restaurant plans")}, {a(SQ_K, "kitchen screen")}, {a(SQ_O, "offline payments")}',
    f'SumUp: {a(SU, "pricing")}, {a(SU_P, "POS Pro")}, {a(SU_K, "kitchen screen")}',
    f'Epos Now: {a(EN, "pricing")}, {a(EN_O, "offline payments")}',
    f'Lightspeed: {a(LS, "pricing")}, {a(LS_R, "restaurant till")}',
    f'Dojo: {a(DOJO_P, "pricing")}. Vesopa: {a("/pricing", "pricing")}, {a("/hardware", "hardware")}'),
 '<p>Square, SumUp, Epos Now, Lightspeed, Dojo, Teya, Barclaycard and Stripe are trade marks of their owners.</p>',
 ]))

# No date: they are dated when they go live. The EPOS post is added last, so it leads the blog.
POSTS = [tap, epos]
if __name__ == '__main__':
    (H / 'compare-posts.json').write_text(json.dumps(POSTS, ensure_ascii=False, indent=1) + '\n', 'utf-8')
    for p in POSTS: print(p['slug'], len(p['body']) // 1024, 'KB', 'seo title', len(p['seo_title']), 'description', len(p['seo_description']), 'excerpt', len(p['excerpt']))
