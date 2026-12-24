import json, pathlib, re, sys
sys.path.append('E:/tools/pylibs')
from PIL import Image
H=pathlib.Path(__file__).parent; U='/uploads/'
def fig(n,alt,cap):
    w,h=Image.open(H/f'img/blog-{n}.jpg').size
    return f'<figure><img src="{U}blog-{n}.jpg" width="{w}" height="{h}" alt="{alt}"><figcaption>{cap}</figcaption></figure>'
def a(u,t): return f'<a href="{u}"'+(' target="_blank" rel="noopener noreferrer"' if u.startswith('http') else '')+f'>{t}</a>'
B='https://backoffice.vesopaepos.com/v2/'; PS='https://play.google.com/store/apps/details?id='
ASP='https://apps.apple.com/gb/app/pontardawe-rfc/id6821217200'
slug=dict(teya='vesopa-epos-certified-by-teya',counter='vesopa-epos-passes-dojo-accreditation-pay-at-counter',online='dojo-online-checkout-approved-vesopa-online-ordering',pont='pontardawe-rfc-club-app-live-app-store-google-play',go='vesopa-go-live-on-google-play',stripe='stripe-joins-dojo-and-teya-on-vesopa-epos',wallet='member-cards-in-google-wallet',lough='loughor-rfc-club-app-on-google-play',xero='send-daily-takings-to-xero-from-vesopa-epos',
 reports='sales-reports-by-email-vesopa-epos',stock='stock-control-in-vesopa-epos',members='club-memberships-in-vesopa-epos',events='sell-event-tickets-online-with-vesopa-epos',points='loyalty-points-worth-every-penny',gift='gift-cards-in-vesopa-epos',local='vesopa-epos-keeps-working-without-internet',qr='qr-pay-customers-pay-on-their-own-phone',ai='vesopa-ai-ask-about-your-takings',bo='new-vesopa-back-office-phone-ipad-computer',welsh='vesopa-in-welsh',
 hosting='vesopa-hosting-is-live',mail='vesopa-business-email',domain='find-your-domain-name-with-vesopa',
 play='vesopa-play-kitchen-display-tv-echo-show')
def b(k,t): return a('/blog/'+slug[k],t)
P=[]
def post(k,date,title,cover,ex,tags,body,seo=None): P.append(dict(slug=slug[k],title=title,seo_title=seo,date=date,cover_url=f'{U}blog-{cover}-cover.jpg',excerpt=ex,seo_description=ex,tags=tags,body='\n'.join(body)))

post('counter','2026-10-12','Vesopa EPOS Passes Dojo Accreditation for Pay at Counter','dojo-counter','Vesopa EPOS passed Dojo’s acceptance testing for Pay at Counter on 12 October 2026. The till sends the amount to the Dojo card machine and records the real result.','Dojo, card payments, EPOS, accreditation',[
'<p>Vesopa EPOS passed Dojo’s acceptance testing for <strong>Pay at Counter</strong> on 12 October 2026. Your till and your Dojo card machine now work as one: ring up the round, press Card, and the amount appears on the machine.</p>',
fig('epos-payment','Vesopa EPOS payment screen showing £19.60 to pay, with Cash and Card buttons','The payment screen in Vesopa EPOS. Press Card and the amount goes to the card machine.'),
'<h2>What was tested</h2><p>Dojo’s team worked through the payment flows with us on Vesopa EPOS 1.16.3. They included:</p>',
'<ul><li>chip and contactless payments</li><li>payments that need a signature, accepted and rejected</li><li>declined cards</li><li>cancelling from the till and from the card machine</li><li>a card machine that is already busy</li><li>payments that run out of time</li><li>refunds, both matched to a sale and on their own</li></ul>',
'<h2>What it means at the till</h2><ul><li><strong>No typing the amount twice.</strong> The total comes from the bill, so there is no keying mistake to find at the end of the night.</li><li><strong>Paid means paid.</strong> If the card was charged, the sale is recorded as paid.</li><li><strong>Failed payments are easy to find.</strong> They have their own tab on the till and in the back office.</li></ul>',
f'<h2>How to switch it on</h2><ol><li>Open {a(B+"card-payments","Card Payments in the back office")}.</li><li>Under <strong>Who takes the cards</strong>, choose Dojo for your tills.</li><li>Open <strong>Pay at Counter</strong> and add your Dojo details.</li></ol>',
fig('card-providers','Card Payments in the Vesopa back office, with Dojo chosen for the tills','Card Payments in the back office. Each part of the business can have its own provider.'),
f'<p>Read more about {a("/dojo-compatible-epos","Vesopa EPOS with Dojo")}, see {b("online","Dojo online checkout")}, or {a("/trial","start a free trial")}.</p>'])

post('online','2026-10-20','Dojo Online Checkout Approved: Every Test Passed First Time','dojo-online','Dojo tested Vesopa’s online ordering checkout on 20 October 2026 and every test passed first time. Customers order from their phone and pay on Dojo’s secure page.','Dojo, online ordering, card payments, QR ordering',[
'<p>On 20 October 2026 Dojo finished testing online checkout on Vesopa’s ordering menu. <strong>Every test passed first time.</strong> Customers can order from their own phone and pay by card on Dojo’s secure payment page.</p>',
fig('dojo-online-screens','Three phone screens of the Pontardawe RFC menu: the menu, an item with its extras, and the table picker','Pontardawe RFC’s menu: browse, choose extras, pick a table.'),
'<h2>How an order works</h2><ol><li>The customer opens the menu and says which table they are at.</li><li>They add food and drinks, with any extras or changes.</li><li>They pay by card on Dojo’s checkout. Card details are entered there and never on the menu itself.</li><li>The paid order goes to the venue.</li></ol>',
'<h2>What happens when a payment goes wrong</h2><p>This is where online ordering often lets people down, so it is what we took most care over:</p>',
'<ul><li><strong>Declined or cancelled:</strong> nothing goes to the kitchen, and the customer can try again or pay at the bar.</li><li><strong>Paid, then closed the browser:</strong> the order is still found and completed, because the result comes from Dojo and not from the customer’s phone.</li><li><strong>Order cancelled by the venue:</strong> the payment is refunded.</li></ul>',
f'<h2>Try it</h2><p>The first venue is Pontardawe RFC. You can look around {a("https://menu.pontardawerfc.com/","the club’s live menu")} now. Please only order if you are at the club.</p>',
f'<h2>Want it for your venue?</h2><p>Each venue applies to Dojo for online checkout on its own account. Dojo explains the steps in its {a("https://support.dojo.tech/s/article/Remote-Payments-Online-Checkout-Activation-Process-UK?language=en_GB","activation guide")}. Once Dojo says yes, the switch is in {a(B+"card-payments","Card Payments")} in your back office.</p>',
f'<p>Paying at the bar instead? See {b("counter","Dojo Pay at Counter")}.</p>'])

post('pont','2026-11-06','Pontardawe RFC’s Club App Is Live on the App Store and Google Play','pontardawe-app','Pontardawe RFC’s own club app arrived on the App Store on 6 November 2026, joining the Android version on Google Play. Members’ card, points and club news in one place.','Pontardawe RFC, club app, membership, loyalty, App Store',[
'<p>Pontardawe RFC has its own app, and it is now on both stores. The iPhone version arrived on the App Store on <strong>6 November 2026</strong>. The Android version has been on Google Play since 24 October.</p>',
f'<p><strong>{a(ASP,"Download for iPhone on the App Store")}</strong><br><strong>{a(PS+"com.vesopaepos.pontardawerfc","Download for Android on Google Play")}</strong></p>',
fig('pontardawe-app-screens','Three screens of the Pontardawe RFC app: members’ card, club news and points history','The members’ card, club news and points history, shown with a sample member.'),
'<h2>What members get</h2><ul><li><strong>A members’ card on the phone.</strong> Show the code at the bar and the members’ discount is applied.</li><li><strong>Points you can see.</strong> Every visit is listed, with what was earned, spent and saved.</li><li><strong>Club news first.</strong> Match days, fixtures and offers, with notifications if you want them.</li><li><strong>Simple sign-in.</strong> Email and password, Apple, Google, a passkey or a one-time code.</li></ul>',
fig('appstore-pontardawe','The Pontardawe RFC app page on the App Store','The app’s page on the App Store.'),
'<h2>The club’s app, on the club’s till</h2><p>The app works with Vesopa EPOS behind the bar. When a member’s code is scanned, the till knows who they are, gives the discount and adds the points. Nobody has to look up a name or carry a plastic card.</p>',
f'<p>Read {a("https://pontardawerfc.com/news/pontardawe-rfc-app-now-on-the-app-store","the club’s own announcement")} or visit {a("https://pontardawerfc.com/","pontardawerfc.com")}.</p>',
f'<h2>An app for your club</h2><p>We build club apps in the club’s own colours and name. {b("lough","Loughor RFC has one too")}. {a("/#try-vesopa","Ask us for a demo")} to see how yours could look.</p>'])

post('stripe','2026-11-08','Stripe Joins Dojo and Teya on Vesopa EPOS','stripe','Stripe approved Vesopa’s Connect platform for live accounts on 8 November 2026. Venues now have another choice of payment provider beside Dojo and Teya.','Stripe, card payments, Tap to Pay, Vesopa Go',[
'<p>On 8 November 2026 Stripe approved Vesopa Software Ltd to create <strong>live connected accounts</strong>. That lets us offer Stripe to venues beside Dojo and Teya.</p>',
fig('card-providers','Card Payments in the Vesopa back office, with tabs for Pay at Counter, Online checkout, Teya, Barclaycard and Stripe','Card Payments in the back office. Stripe has its own tab, and can be chosen for Tap to Pay.'),
'<h2>What Stripe can do in Vesopa</h2><ul><li><strong>Tap to Pay</strong> in Vesopa Go, so a supported Android phone can take a contactless card.</li><li><strong>Online payments</strong>, such as QR payments.</li><li><strong>Memberships.</strong></li></ul><p>The venue chooses which of these use Stripe. Turning Stripe on does not change your Dojo or Teya set-up.</p>',
'<h2>Your account, your money</h2><p>Each venue has its own Stripe account, connected to Vesopa. Stripe checks the business before it can take payments, then pays out to the venue’s bank account.</p>',
f'<h2>Getting started</h2><p>Stripe is switched on venue by venue. Email {a("mailto:info@vesopasoftware.com","info@vesopasoftware.com")} and we will set it up with you. You will find it in {a(B+"card-payments","Card Payments")} in the back office.</p>',
f'<p>We use Stripe ourselves: the hardware shop and subscriptions on this website are paid through it. See {a("/card-machines","all the card machines and providers we work with")}, or read about {b("go","Vesopa Go")}.</p>'])

post('wallet','2026-11-17','Member Cards in Google Wallet, Approved by Google','google-wallet','Google approved Vesopa Software Ltd for Google Wallet passes on 17 November 2026. Members can keep their club or loyalty card in the wallet on their phone.','Google Wallet, loyalty, membership, gift cards',[
'<p>Google approved Vesopa Software Ltd to issue passes in <strong>Google Wallet</strong> on 17 November 2026. Your members can keep their card in the wallet that is already on their phone, next to their bank cards.</p>',
fig('wallet-designer','The Wallet Passes page in the Vesopa back office, with colour choices and a preview of a loyalty card','Wallet Passes in the back office, showing a sample loyalty card for our test venue.'),
'<h2>Five kinds of card</h2><ul><li>Loyalty</li><li>Membership</li><li>Gift card</li><li>Staff</li><li>Offer</li></ul><p>Each one can have its own colours, picture and wording, so it looks like your venue and not like ours.</p>',
'<h2>For the member</h2><p>They press <strong>Add to Google Wallet</strong> in the club’s app and save the card. It carries their name, number and points, with a code to scan at the till. When the points change, the card updates itself.</p>',
f'<h2>For the venue</h2><p>There are no plastic cards to print or replace. Design yours in {a(B+"wallet","Wallet Passes")} in the back office.</p>',
f'<p>See it in a real club app: {b("pont","Pontardawe RFC")} and {b("lough","Loughor RFC")}. New to Vesopa? {a("/trial","Start a free trial")}.</p>'])

post('lough','2026-11-23','Loughor RFC’s Club App Is on Google Play','loughor-app','Loughor RFC’s members’ app was released on Google Play on 23 November 2026, with a members’ card, points and club news in the club’s own blue.','Loughor RFC, club app, membership, loyalty, Google Play',[
'<p>Loughor RFC is the second rugby club with its own app from Vesopa. It was released on Google Play on <strong>23 November 2026</strong>, in the club’s own blue and with its own crest.</p>',
f'<p><strong>{a(PS+"com.vesopaepos.loughorrfc","Download for Android on Google Play")}</strong></p>',
fig('loughor-app-screens','Three screens of the Loughor RFC app: members’ card, club news and points history','The members’ card, club news and points history, shown with a sample member.'),
'<h2>What is in the app</h2><ul><li><strong>Members’ card:</strong> show the code at the bar and the discount is applied.</li><li><strong>Points:</strong> what you have earned, spent and saved at the club.</li><li><strong>News:</strong> match days, fixtures and offers, straight to your phone.</li></ul>',
fig('play-loughor','The Loughor RFC app page on Google Play','The app’s page on Google Play.'),
f'<h2>One system, each club its own look</h2><p>Loughor’s app and {b("pont","Pontardawe RFC’s app")} run on the same Vesopa system, but members only ever see their own club: its name, its crest and its news.</p>',
f'<p>Would your club like one? {a("/#try-vesopa","Ask us for a demo")}.</p>'])

post('xero','2026-12-15','Send Your Daily Takings to Xero from Vesopa EPOS','xero','If you use Xero, you can connect it to Vesopa EPOS yourself. Your takings go across each day, so nobody types them in.','Xero, accounting, back office, VAT, reports',[
'<p><strong>Use Xero? Connect it to Vesopa.</strong> Your takings go to Xero each day, so nobody has to type them in.</p>',
fig('xero-days','A list of trading days in the Vesopa back office, each marked Sent, with sales and paid totals','Each day, what was sent and what was paid. Shown with sample figures.'),
f'<h2>Connect in four steps</h2><ol><li>Open {a(B+"accounting","Accounting (Xero)")} in your back office.</li><li>Press <strong>Connect to Xero</strong> and sign in to your own Xero.</li><li>Choose which accounts your sales, cash and cards go to.</li><li>Press <strong>Send</strong>. After that it can go by itself every day.</li></ol>',
fig('xero-accounts','The Accounting (Xero) page with a connected organisation and account choices','You choose every account. Shown connected to a sample company.'),
'<h2>What goes across</h2><ul><li>One invoice for each day’s sales.</li><li>A payment for each way people paid: cash, card or gift card.</li><li>VAT, at the rates you choose.</li></ul>',
'<h2>Good to know</h2><ul><li>It works with your own Xero account. We never see your Xero password.</li><li>You can look at a day before you send it, and send it again if something changed.</li><li>You can disconnect at any time.</li></ul>',
f'<p>Not sure which accounts to choose? Ask your accountant, or email {a("mailto:info@vesopasoftware.com","info@vesopasoftware.com")} and we will help.</p>',
'<p><em>Vesopa is not a Xero partner. Xero is a trademark of Xero Limited.</em></p>'])

post('teya','2026-12-16','Vesopa EPOS Is Now Certified by Teya','teya-certified','Teya awarded Vesopa its Certificate of Integration on 16 December 2026, covering sales, refunds and voids on Teya card machines linked to the till.','Teya, card payments, EPOS, certification',[
'<p>Vesopa is now certified by <strong>Teya</strong>. On 16 December 2026 we received Teya’s Certificate of Integration, which confirms that Vesopa completed Teya’s certification process and meets its standards.</p>',
'<table><tbody><tr><th>Integration</th><td>POSLink SDK</td></tr><tr><th>Tested</th><td>Sale, refund and void</td></tr><tr><th>Certified</th><td>16 December 2026</td></tr><tr><th>Renewal</th><td>16 December 2027</td></tr></tbody></table>',
'<h2>What it means for your venue</h2><p>If you use Teya, your Windows till and card machine can talk to each other. The till sends the total, the customer pays, and the result comes back to the bill. Refunds and cancellations work the same way.</p>',
'<h2>Pairing takes a code</h2><ol><li>In the till’s settings, open Card Payments, choose Teya and press <strong>Pair card machine</strong>.</li><li>On the Teya card machine, open Menu, then POS integration, and turn it on.</li><li>Choose <strong>Enter pairing code</strong> and type the code from the till.</li></ol>',
fig('teya-till-settings','Card Payments settings on a Vesopa till, with Teya selected and a Pair card machine button','Teya in the till’s settings, captured during certification testing.'),
fig('teya-pairing-code','A pairing code shown on the till, waiting for the card machine','The pairing code on the till. Each code lasts a few minutes.'),
f'<h2>Choose who takes your cards</h2><p>Teya sits beside {b("counter","Dojo")} and {b("stripe","Stripe")} in Vesopa. Different tills can use different providers, and you can change it in {a(B+"card-payments","Card Payments")} in the back office.</p>',
'<p>This certificate covers card machines at the till. It does not cover online payments.</p>',
f'<p>Read more about {a("/teya-compatible-epos","Vesopa EPOS with Teya")}, or {a("/trial","start a free trial")}.</p>'])

post('go','2026-12-18','Vesopa Go Is Live on Google Play','vesopa-go','Vesopa Go is live on Google Play for Android phones, tablets and Android TV: a till, kitchen screen, customer display and card reader in one app.','Vesopa Go, Google Play, Android, mobile till, kitchen screen',[
'<p><strong>Vesopa Go is live on Google Play</strong> for Android phones, tablets and Android TV. It puts the till, the kitchen screen and the customer display in one app, and your back office decides which job each device does.</p>',
f'<p><strong>{a(PS+"com.vesopa.go","Get Vesopa Go on Google Play")}</strong></p>',
fig('vesopa-go-screens','Three phone screens of Vesopa Go: the till, the payment screen and QR Pay','Vesopa Go on a phone: ring up, take payment, or let the customer scan to pay.'),
'<h2>One app, five jobs</h2><ul><li><strong>EPOS:</strong> orders and payments, at the counter or the table.</li><li><strong>Kitchen:</strong> every ticket on the wall, oldest first.</li><li><strong>Customer display:</strong> the bill as it is rung up.</li><li><strong>Standalone till:</strong> a whole till on one tablet, with no Windows PC.</li><li><strong>Vesopa Reader:</strong> takes contactless cards, where Tap to Pay is switched on for your venue.</li></ul>',
fig('tv-kitchen','Vesopa Go on a TV showing kitchen tickets by table','A TV as the kitchen screen, shown with sample orders.'),
'<h2>Turn a TV into a kitchen screen</h2><ol><li>Install Vesopa Go from Google Play on the TV.</li><li>Scan the code on the TV with a phone that is signed in.</li><li>Choose Kitchen or Customer display.</li></ol>',
'<h2>Works beside your tills</h2><p>Use Go on its own, or add it to the Windows tills you already have. Open bills move between them, and every sale lands in the same back office.</p>',
fig('play-vesopa-go','The Vesopa Go page on Google Play','Vesopa Go on Google Play.'),
f'<p>Read {a("https://go.vesopa.com/blog/vesopa-go/","the full story on go.vesopa.com")}, visit {a("https://go.vesopa.com/","the Vesopa Go website")}, or see {a("/pricing","pricing")}. On iPhone or iPad? The app is still in testing, and you can join from the Vesopa Go website.</p>'])


D='https://backoffice.vesopaepos.com/v2/'
post('reports','2026-09-22','Sales Reports in Your Inbox, Without Asking','reports','Choose a report, a time and an email address. Vesopa EPOS sends your sales figures by itself, every day, week or month.','reports, sales, back office, email',[
'<p>The figures are only useful if you see them. With <strong>Scheduled Reports</strong>, Vesopa sends them to you: choose a report, choose when, and it arrives by email.</p>',
fig('n-reports','A list of scheduled reports in the Vesopa back office','Scheduled Reports, shown with sample schedules.'),
'<h2>Ideas to start with</h2><ul><li>Yesterday’s takings, to the owner, every morning.</li><li>Sales by department, to the kitchen, every Monday.</li><li>Staff sales, for payroll.</li><li>Stock value, on the first of the month.</li></ul>',
'<h2>Nothing gets missed</h2><p>If a report cannot go out on time, it is sent late and still covers the right day. Each one is recorded, so you can see that it went.</p>',
f'<p>Set yours up in {a(D+"reports/schedules","Scheduled Reports")}. For questions there and then, see {b("ai","Vesopa AI")}.</p>'])

post('stock','2026-09-27','Know What Is on the Shelf: Stock Control in Vesopa EPOS','stock','Every sale takes from stock. Deliveries, wastage and stock takes put it right. See what is low, what is out and what your stock is worth.','stock control, stock take, wastage, suppliers, back office',[
'<p>Stock control is built into Vesopa EPOS. Every sale takes from stock by itself, so the count on the screen is close to the count on the shelf.</p>',
fig('n-stock','Stock Levels in the Vesopa back office, with stock value, items out of stock and items running low','Stock Levels, shown with sample products.'),
'<h2>What you can do</h2><ul><li><strong>Order and receive:</strong> send orders to suppliers and book deliveries in.</li><li><strong>Count:</strong> do a full stock take, or check a few items.</li><li><strong>Record wastage:</strong> dropped, out of date or line cleaning, by the case or the unit.</li><li><strong>Build recipes:</strong> sell a gin and tonic, and the gin and the tonic both come off.</li></ul>',
fig('n-stock-takes','A list of completed stock takes with the difference in value for each','Each stock take shows the difference in money.'),
f'<p>Open {a(D+"stock","Stock Levels")} in the back office. Want the value every month? {b("reports","Have it emailed to you")}.</p>'])

post('members','2026-10-04','Run Your Club’s Memberships from the Till You Already Have','members','Plans, family members, renewals and classes, all in Vesopa EPOS. Members can pay online, and the bar knows who they are.','membership, clubs, renewals, loyalty',[
'<p>A club should not need one system for the bar and another for its members. <strong>Memberships</strong> in Vesopa EPOS puts both in one place.</p>',
fig('n-members','The Memberships page with active members, renewals due and members waiting for approval','Memberships, shown with sample members.'),
'<h2>For the club</h2><ul><li>Make your own plans, with your own prices.</li><li>See who runs out in the next two weeks.</li><li>Approve new members, or freeze a membership.</li><li>Keep a family together.</li><li>Run classes for members.</li></ul>',
'<h2>For the member</h2><ul><li>Join and renew online.</li><li>Carry the card in the club’s app.</li><li>Get the members’ price at the bar without asking.</li></ul>',
f'<p>See it in {a(D+"memberships","Memberships")}, or in a real club: {b("pont","Pontardawe RFC’s app")}. {a("/#try-vesopa","Ask us for a demo")}.</p>'])

post('events','2026-10-11','Sell Event Tickets Online and Scan Them at the Door','events','Quiz nights, live music and match days: sell tickets on your own website, see who is coming, and scan the code at the door with your till.','events, tickets, clubs, online payments',[
'<p>Selling tickets should not mean a cash tin and a list on paper. <strong>Events &amp; Tickets</strong> in Vesopa EPOS sells them online and checks them at the door.</p>',
fig('n-events','The Events and Tickets page with upcoming events, tickets sold and money taken','Events &amp; Tickets, shown with sample events.'),
'<h2>How it works</h2><ol><li>Add your event, the ticket types and how many you have.</li><li>People buy on your website and pay by card.</li><li>Each ticket has its own QR code.</li><li>Scan the code at the door. The same ticket cannot be used twice.</li></ol>',
'<h2>Good for</h2><ul><li>Match days</li><li>Quiz nights and live music</li><li>Christmas and New Year parties</li></ul>',
f'<p>Online payments need an online card account, such as {b("online","Dojo online checkout")}. Find it in {a(D+"events","Events &amp; Tickets")}, or {a("/#try-vesopa","ask us to show you")}.</p>'])

post('points','2026-10-22','Loyalty Points Worth Every Penny','points','Points in Vesopa EPOS now pay the exact price. A £3.35 pint takes £3.35 of points, and the rest stays on the card.','loyalty, points, rewards, customers',[
'<p>A pint costs £3.35. Many loyalty schemes would take £4 of points, or leave a few pence to find. From 22 October 2026, Vesopa EPOS takes <strong>exactly £3.35</strong> and leaves the rest on the card.</p>',
fig('n-points','Loyalty Schemes in the Vesopa back office, with rewards, times and customers for each','Loyalty Schemes, shown with sample schemes.'),
'<h2>At the till</h2><ul><li>Scan the member’s card or app.</li><li>Press <strong>Points</strong>. The till offers to clear the bill, or use less.</li><li>Pay the whole bill with points, or part of it.</li></ul>',
'<h2>Set your own rules</h2><p>Choose how many points a pound earns, what they are worth, and when the scheme runs. You can have more than one: regulars, staff and happy hour can each be different.</p>',
f'<p>Set it up in {a(D+"loyalty-schemes","Loyalty Schemes")}. Members can see their points in {b("wallet","Google Wallet")} and in their club’s app.</p>'])

post('gift','2026-10-26','Sell, Top Up and Spend Gift Cards at the Till','gift','Swipe or scan a gift card to sell it, top it up or spend it. Vesopa EPOS keeps every balance, and shows what you still owe.','gift cards, vouchers, till, christmas',[
'<p>Gift cards bring people back, often with a friend. In Vesopa EPOS you can <strong>sell, top up and spend</strong> them at the till, with a swipe or a scan.</p>',
fig('n-gift','The Gift Cards page with cards issued, active cards and the balance outstanding','Gift Cards, shown with sample cards.'),
'<h2>Simple for staff</h2><ul><li>Swipe the card and type the amount to sell it or top it up.</li><li>To spend it, choose <strong>Gift Card</strong> on the payment screen and swipe.</li><li>If the bill is more than the card, pay the rest another way.</li></ul>',
'<h2>Clear for the owner</h2><ul><li>See every card, its balance and its history.</li><li>See the total you still owe in goods.</li><li>Stop a lost card.</li></ul>',
f'<p>Look in {a(D+"gift-cards","Gift Cards")} in the back office. A card can also live on a phone: see {b("wallet","Google Wallet cards")}.</p>'])

post('local','2026-10-27','No Internet? Your Tills Keep Talking to Each Other','local','Vesopa tills, kitchen screens and customer displays now share tables and orders over your own network, so service carries on when the internet drops.','offline, network, tables, kitchen screen, reliability',[
'<p>The internet always seems to drop on a Saturday night. Since 27 October 2026, Vesopa’s Windows tills, kitchen screens and customer displays talk to each other <strong>over your own network</strong>, not only through the internet.</p>',
fig('n-local','The Table Designer in the Vesopa back office, with numbered tables in a restaurant','One table plan, shared by every till.'),
'<h2>What carries on</h2><ul><li>Open a table on one till and pay it on another.</li><li>Orders still reach the kitchen screen.</li><li>The customer display still shows the bill.</li></ul>',
'<h2>No single till to rely on</h2><p>One till leads. If it is switched off, another takes over by itself. When the internet is back, everything goes to the back office.</p>',
'<h2>What still needs the internet</h2><p>Card payments. The card company has to say yes, so a card machine needs its own connection. Many machines have a SIM card for this.</p>',
f'<p>Everything between your devices is encrypted, and only devices signed in to your venue can join. {a("/hardware","See our tills and screens")}.</p>'])

post('qr','2026-11-02','QR Pay: Customers Pay on Their Own Phone','qr','Show a QR code, and the customer pays with a card, Apple Pay or Google Pay on their own phone. No app and no card machine needed.','QR Pay, Vesopa Go, card payments, Apple Pay, Google Pay',[
'<p>The card machine is at the other end of the bar, and table six wants to go. With <strong>QR Pay</strong> in Vesopa Go, show them a code and they pay on their own phone.</p>',
fig('n-qr','Vesopa Go showing the payment screen, a QR code to scan, and the paid screen','Choose QR Pay, show the code, and see it paid.'),
'<h2>How it works</h2><ol><li>Open the bill in Vesopa Go and choose <strong>QR Pay</strong>.</li><li>The customer scans the code with their camera.</li><li>They pay with a card, Apple Pay or Google Pay.</li><li>Your screen says <strong>Paid</strong>, and the bill closes.</li></ol>',
'<h2>Safe for both sides</h2><p>The customer pays on the card company’s own page. The bill is only marked as paid when the card company says so. You can also send the link by email.</p>',
f'<p>You need {b("online","Dojo online checkout")} for your venue. Get {b("go","Vesopa Go")} on Google Play to try it.</p>'])

post('ai','2026-12-09','Ask Vesopa AI How Your Business Is Doing','ai','Ask a question in plain English and get an answer from your own sales. Vesopa AI looks at takings, stock, profit and staff, and shows its working.','Vesopa AI, reports, sales, business advice',[
'<p>Why was Tuesday so quiet? What is about to run out? <strong>Vesopa AI</strong> in the back office answers questions like these in plain English, from your own figures.</p>',
fig('n-ai','Vesopa AI with a morning briefing, takings, things that need attention and best sellers','The daily briefing, shown with sample figures.'),
'<h2>What you can ask</h2><ul><li>Why were takings down last week?</li><li>Which products sell best on a Friday?</li><li>What should I order before the weekend?</li><li>Which items make the least profit?</li></ul>',
'<h2>Numbers you can trust</h2><ul><li>Every figure comes from your own sales records.</li><li>Each answer says which dates it covers.</li><li>It can only read. It cannot change a price or touch a sale.</li></ul>',
f'<p>Open {a(D+"vesopa-ai","Vesopa AI")} in your back office. If you prefer the figures by email, see {b("reports","Scheduled Reports")}.</p>'])

post('bo','2026-12-10','A New Back Office for Your Phone, iPad and Computer','bo','The Vesopa back office has been redesigned. It is quicker to find things, easier to read, and works properly on a phone.','back office, iPad, mobile, design, product news',[
'<p>On 10 December 2026 we opened a new Vesopa back office. It does everything the old one did, but it is easier to use, and it works properly <strong>on a phone</strong>.</p>',
fig('n-bo','The new back office Home page with today’s takings and a list of things that need attention','Home shows today first. Shown with sample figures.'),
'<h2>What is better</h2><ul><li><strong>Home shows today.</strong> See your takings, best sellers and what needs attention.</li><li><strong>Find anything.</strong> Type what you want, such as “change a price”.</li><li><strong>Light or dark.</strong> Choose what suits your eyes.</li><li><strong>Help on every page.</strong> Press the small i to see what a page is for.</li></ul>',
fig('n-bo-phone','Three phone screens of the back office: Home, Sales Explorer and Stock Levels','On a phone: Home, sales and stock.'),
'<h2>Put it on your home screen</h2><p>Open the back office on your phone and choose <strong>Install</strong>. It then opens like any other app.</p>',
f'<p>{a(D,"Open the back office")}. It speaks Welsh too: read {b("welsh","Vesopa in Welsh")}.</p>'])

post('welsh','2026-12-22','Vesopa Now Speaks Welsh','welsh','Vesopa now works in Welsh: the till, the kitchen screen, the customer display, the kiosk, Vesopa Go, the back office and our websites.','Welsh, Cymraeg, Wales, product news',[
'<p><strong>Croeso!</strong> Vesopa is made in Wales, and now it speaks Welsh. From 22 December 2026 you can use our apps, back office and websites in Welsh or English.</p>',
fig('n-welsh-bo','The Vesopa back office Home page in Welsh','The back office in Welsh. Shown with sample figures.'),
'<h2>Where you will find it</h2><ul><li>Vesopa EPOS, the till</li><li>Vesopa Kitchen, the kitchen screen</li><li>Vesopa Customer Display</li><li>Vesopa Express, the self-service kiosk</li><li>Vesopa Go</li><li>The back office</li><li>Our websites and sign-in pages</li></ul>',
fig('n-welsh-site','The VesopaEPOS.com home page in Welsh','This website in Welsh.'),
f'<h2>How to switch</h2><ul><li><strong>On this website:</strong> press <strong>Cymraeg</strong> at the top, or go to {a("/cy/","vesopaepos.com/cy")}.</li><li><strong>In the apps:</strong> open Settings. Language is first in the list.</li><li><strong>In the back office:</strong> open More, then Language. Each person can choose their own.</li></ul>',
'<p>You need the latest version of each app. Ask us if yours has not been updated yet.</p>',
f'<p>Seen a word that could be better? Tell us at {a("mailto:info@vesopasoftware.com","info@vesopasoftware.com")}. Diolch!</p>'])


H2='https://cloud.vesopa.com/'
post('hosting','2026-12-22','Vesopa Hosting Is Live','hosting','Get your business online with Vesopa Hosting: a website, a domain name and email in one place, from £2.99 a month when you pay for a year.','Vesopa Hosting, web hosting, website, domains',[
'<p>We told you it was coming, and now it is open. <strong>Vesopa Hosting</strong> gives your business a website, a domain name and email in one place, from the people who make your till.</p>',
f'<p><strong>{a(H2,"Visit cloud.vesopa.com")}</strong></p>',
fig('n-hosting','The Vesopa Hosting plans Starter, Business and Pro with their monthly prices','The three plans on cloud.vesopa.com.'),
'<h2>The plans</h2><table><tbody><tr><th>Plan</th><th>Price a month, paid yearly</th><th>Websites</th><th>Mailboxes</th></tr><tr><td>Starter</td><td>£2.99</td><td>1</td><td>5</td></tr><tr><td>Business</td><td>£5.99</td><td>25</td><td>50</td></tr><tr><td>Pro</td><td>£11.99</td><td>100</td><td>200</td></tr></tbody></table><p>Prices on 22 December 2026. The price stays the same when you renew.</p>',
'<h2>In every plan</h2><ul><li>A free security certificate, renewed for you.</li><li>A free domain name when you pay for a year or more.</li><li>Backups.</li><li>WordPress in one click.</li><li>30 days to change your mind.</li></ul>',
'<h2>No website yet?</h2>',
f'<p>Try the {a(H2+"build","site builder")}. Tell it about your business in a sentence and watch it make your website. Already have one? {a(H2+"transfer","We will move it for you")}, free.</p>',
f'<p>Next: {b("domain","find your domain name")} and {b("mail","get email at your own name")}.</p>'])

post('mail','2026-12-22','Business Email at Your Own Name','mail','Look the part with email such as hello@yourbusiness.co.uk. Vesopa business email starts at £1.49 a month for each mailbox, paid yearly.','business email, Vesopa Mail, webmail, Vesopa Hosting',[
'<p>An address such as <strong>hello@yourbusiness.co.uk</strong> looks better on a menu, a van or an invoice than a free one. Vesopa business email gives you that.</p>',
f'<p><strong>{a(H2+"email","See the email plans")}</strong></p>',
fig('n-mail-plans','The Email Lite and Email Pro plans with their prices for each mailbox','The email plans on cloud.vesopa.com.'),
'<h2>What it costs</h2><ul><li><strong>Email Lite:</strong> £1.49 a month for each mailbox, with 10 GB of space.</li><li><strong>Email Pro:</strong> £2.99 a month for each mailbox, with 50 GB of space.</li></ul><p>These are the prices on 22 December 2026 when you pay for a year. Vesopa Hosting plans come with mailboxes too.</p>',
'<h2>Read it anywhere</h2>',
f'<p>Open {a("https://mail.vesopa.com/","mail.vesopa.com")} in any browser and sign in with your email address and password. You can also add it to the mail app on your phone or computer.</p>',
fig('n-mail','The Vesopa Mail sign-in page on a computer and on a phone','Vesopa Mail at mail.vesopa.com.'),
'<h2>Moving from somewhere else?</h2><p>We can move your old messages and folders for you, free.</p>',
f'<p>You need a domain name first. {b("domain","Find yours here")}, or see {b("hosting","Vesopa Hosting")}.</p>'])

post('domain','2026-12-22','Find Your Domain Name with Vesopa','domain','Type your business name and see which web addresses are free. Vesopa sells 680 endings, and shows the renewal price before you buy.','domain names, domain search, website, Vesopa Hosting',[
'<p>Your domain name is your address on the internet, such as <strong>yourbusiness.co.uk</strong>. Type a name, and Vesopa shows you straight away if it is free.</p>',
f'<p><strong>{a(H2+"domains","Search for a domain name")}</strong></p>',
fig('n-domain','Domain search results showing which endings are free and what each one costs','A search on cloud.vesopa.com, with first-year prices.'),
'<h2>What it costs</h2><table><tbody><tr><th>Ending</th><th>First year</th><th>Each year after</th></tr><tr><td>.co.uk</td><td>£6.99</td><td>£9.99</td></tr><tr><td>.uk</td><td>£6.99</td><td>£9.99</td></tr><tr><td>.com</td><td>£9.99</td><td>£14.99</td></tr></tbody></table>',
f'<p>Prices on 22 December 2026, with VAT. We sell 680 endings: {a(H2+"domains/pricing","see them all, with renewal prices")}.</p>',
'<h2>Included with every name</h2><ul><li>Your home address kept off the public record, where the rules allow it.</li><li>A lock, so nobody can move your name without you.</li><li>Email forwarding to an inbox you already use.</li><li>Full control of your settings.</li></ul>',
'<h2>Three tips for a good name</h2><ul><li>Keep it short and easy to spell.</li><li>Say it out loud. Would somebody type it correctly?</li><li>Buy it when you find it. Names go quickly.</li></ul>',
f'<p>Then put it to work with {b("hosting","a website")} and {b("mail","business email")}.</p>'])


Y='https://play.vesopa.com/'
MAIL=a("mailto:info@vesopasoftware.com?subject=Vesopa%20Play","info@vesopasoftware.com")
post('play','2026-12-23','Vesopa Play: Put Your Orders on a TV or Echo Show','play','Use a TV, Chromecast or Echo Show as a kitchen display or an order ready screen, and choose the music too. A step-by-step guide to Vesopa Play.','Vesopa Play, kitchen display, order ready screen, customer display, Echo Show, Chromecast, music',[
'<p>A kitchen display is one of the best things you can add to a busy café, pub or club. It is also one of the easiest to put off, because it usually means buying a special screen. <strong>Vesopa Play</strong> lets you use a screen you may already own: a Google TV, a TV with a Chromecast, or an Amazon Echo Show.</p>',
f'<p>This guide shows you what it does, how to set it up, and what to know before you start. You can also see it at {a(Y,"play.vesopa.com")}.</p>',
fig('play-overview','A kitchen display on a TV above the pass, an order ready screen on a wall, and an Echo Show with a customer’s bill','1: the Kitchen Display. 2: order numbers to collect. 3: the customer’s bill on an Echo Show.'),
'<h2>What is Vesopa Play?</h2><p>Vesopa Play is part of Vesopa EPOS and Vesopa Go. It does two jobs from one page:</p>',
'<ul><li><strong>Screens.</strong> Send your kitchen orders, a customer’s bill or the numbers ready to collect to a TV or an Echo Show.</li><li><strong>Music.</strong> Choose a song, a playlist and a speaker from the till or your phone, using your own Spotify or Apple Music.</li></ul>',
'<p>Nothing is stored on the TV. The orders come from your till, so there is nothing to type in twice.</p>',
'<h2>What you need</h2><ul><li>Vesopa EPOS on your till, or Vesopa Go on a phone or tablet.</li><li>A Google TV, a TV with a Chromecast, or an Amazon Echo Show.</li><li>Wi-Fi. For a TV, your phone and the TV must be on the same network.</li></ul>',
'<p>For music you also need Spotify Premium or an Apple Music subscription.</p>',
'<h2>Step 1: Open Vesopa Play</h2><ul><li><strong>In Vesopa Go:</strong> open <strong>More</strong>, then <strong>Vesopa Play</strong>.</li><li><strong>On the till:</strong> open <strong>Functions</strong>, then <strong>Vesopa Play</strong>.</li></ul><p>Everything is on one page.</p>',
fig('play-home','The Vesopa Play page on a tablet, with numbers beside the screens, speakers, music service, song controls and playlists','The Vesopa Play page. The songs here are made up.'),
'<ol><li><strong>Screens:</strong> every TV and Echo, and what each one shows now.</li><li><strong>Speakers:</strong> where the music is playing.</li><li><strong>Music service:</strong> Spotify or Apple Music.</li><li><strong>The song:</strong> pause, skip, or change the volume.</li><li><strong>Playlists:</strong> tap one to start it.</li></ol>',
'<h2>Step 2: Turn a TV or Echo Show into a kitchen display</h2><p>This takes three taps.</p>',
fig('play-choose','Two phone screens: the Add button beside Screens, then an Echo Show with Kitchen Display chosen','Add a screen, choose the device, then choose what it shows.'),
'<ol><li>Beside <strong>Screens</strong>, tap <strong>Add</strong>.</li><li>Tap the TV or Echo you want to use.</li><li>Tap <strong>Kitchen Display</strong>.</li></ol>',
'<p>The orders appear as the till sends them, with the oldest first. Each one shows the order number, the table and how long it has been waiting. A rushed order turns amber, so the team can see what to cook next.</p><p><strong>Tip:</strong> put the screen where the chef can see it without turning round, and away from steam and splashes. A TV on the wall by the pass works well.</p>',
'<h2>Step 3: Show an order ready screen to your customers</h2><p>Do people stand at the counter asking if their food is ready? Give them a screen to look at. Add another TV or Echo Show and choose <strong>Customer Display</strong>.</p>',
fig('play-collect','An order ready screen on a wall, with numbers to collect on the left and numbers being made on the right','An order ready screen for collections.'),
'<ol><li><strong>Please collect:</strong> these orders are ready.</li><li><strong>Being made:</strong> these are still in the kitchen.</li></ol>',
'<p>When the kitchen finishes an order, its number moves across. While a sale is being rung up, the same screen can show the bill, so customers can check it before they pay. Your own adverts can play in between, such as the Sunday lunch menu or next week’s quiz.</p>',
'<h2>Step 4: Use an Echo Show with Alexa</h2><p>An Echo Show is small enough for a shelf or a food truck, and the kitchen can talk to it with messy hands.</p>',
f'<ol><li>Go to {a(Y+"alexa","play.vesopa.com/alexa")} and sign in with your Vesopa account.</li><li>Connect your Amazon account. You only do this once.</li><li>Say <strong>“Alexa, open Vesopa Screen”</strong>.</li></ol>',
fig('play-echo','Kitchen orders on an Echo Show, with the words Order 12 is ready','Kitchen orders on an Echo Show. Say an order is ready, or swipe it.'),
'<p>Then try saying:</p><ul><li>“Alexa, ask Vesopa Screen what’s next.”</li><li>“Alexa, ask Vesopa Screen how many orders are waiting.”</li><li>“Alexa, tell Vesopa Screen order 12 is ready.”</li></ul><p>Made a mistake? You can bring an order back for 30 minutes. An Echo with no screen, such as an Echo Pop, can ring a bell for each new order.</p>',
'<h2>Step 5: Connect your music</h2><p>In Vesopa Play, press <strong>Connect</strong>. It shows you a short code.</p>',
fig('play-code','The play.vesopa.com page with a box to type a code and a button to sign in with Vesopa','Connect your music at play.vesopa.com.'),
f'<ol><li><strong>Have a code?</strong> Type it at {a(Y,"play.vesopa.com")} and press <strong>Continue</strong>.</li><li><strong>No code?</strong> Press <strong>Connect with Vesopa</strong> and choose your venue.</li></ol>',
'<p>Then sign in to Spotify or Apple Music on their own page. Vesopa never sees that password. When you are connected, choose where the music plays.</p>',
fig('play-speakers','The list of speakers in Vesopa Play, with numbers beside the volume, the speaker playing now, a group and a sleeping speaker','Choose a speaker.'),
'<ol><li><strong>Volume:</strong> slide to turn it up or down.</li><li><strong>Playing:</strong> the speaker in use now.</li><li><strong>A group:</strong> several speakers together. Make groups in the Google Home or Alexa app.</li><li><strong>Wake:</strong> tap this if a speaker is asleep.</li></ol>',
'<p>Apple Music works a little differently. It plays on the device where you connected it, and on AirPlay speakers from an iPhone, iPad or Mac.</p>',
'<h2>Before you play music to customers</h2><p>Please read this part. Spotify and Apple Music subscriptions are for <strong>personal use</strong>. Connecting one to Vesopa Play does not give you the right to play it to the public.</p>',
f'<ul><li>In the UK, most venues that play music to customers or staff need {a("https://pplprs.co.uk/restaurants-cafes-themusiclicence/","TheMusicLicence")} from PPL PRS.</li><li>That licence does not change a music service’s own rules. PPL PRS explains this on its {a("https://pplprs.co.uk/background-music/streaming/","page about streaming")}.</li><li>For music in the bar or restaurant, use a service that allows business use.</li></ul>',
'<p>The screens in steps 2, 3 and 4 have nothing to do with music licences. You can use them without connecting any music.</p>',
'<h2>Make it look like yours</h2><p>Your screens can use your own logo and colour in place of ours. You can also turn off movement, and choose whether adverts play. Look for the gear at the top of Vesopa Play.</p>',
'<h2>Common questions</h2>',
'<h3>Can I use any TV as a kitchen display?</h3><p>It needs Google TV, or a Chromecast plugged into it. If you are not sure, look for the Cast sign in an app such as YouTube.</p>',
'<h3>My TV is not in the list. What should I do?</h3><p>Check that the TV is on, and that your phone is on the same Wi-Fi. Guest Wi-Fi often keeps devices apart, so use your main network. On an iPhone or iPad, allow Local Network for Vesopa Go in Settings.</p>',
'<h3>Can customers change the customer display?</h3><p>It has no buttons to press. On an Echo Show, turn on <strong>Lock the customer display</strong> in Alexa settings, so nobody can ask it for another screen.</p>',
f'<h3>Do I still need a kitchen printer?</h3><p>That is up to you. Many kitchens like paper as well. You can {a("/hardware","see our kitchen printers and screens")} here.</p>',
'<h2>How to get Vesopa Play</h2><p>We are opening Vesopa Play to venues <strong>a few at a time</strong>. Spotify and Alexa need us to add your account first, and you need the newest version of Vesopa Go or the till.</p>',
f'<p>Email {MAIL} with the name of your venue and what you would like to use: a TV, an Echo Show, music, or all three. We will switch it on and help you set it up.</p>',
f'<p>New to Vesopa? {a("/trial","Start a free trial")}, or read about {b("go","Vesopa Go")} and {b("local","tills that keep working without the internet")}.</p>',
'<p><em>Spotify is a trademark of Spotify AB. Apple Music is a trademark of Apple Inc. Alexa and Echo are trademarks of Amazon.com, Inc. or its affiliates. Google TV and Chromecast are trademarks of Google LLC. None of them endorses Vesopa.</em></p>'],
 seo='Kitchen Display on a TV or Echo Show: Vesopa Play')

P.sort(key=lambda p:p['date'])
for p in P:
    assert len(p['excerpt'])<=300 and len(p['tags'])<=255
    for i in re.findall(r'src="/uploads/([^"]+)"',p['body'])+[p['cover_url'].split('/')[-1]]: assert (H/'img'/i).exists(),i
json.dump(P,open(H/'posts.json','w',encoding='utf-8'),ensure_ascii=False,indent=1)
print(len(P)); print('\n'.join(sorted(set(re.findall(r'href="([^"]+)"',' '.join(p['body'] for p in P))))))
