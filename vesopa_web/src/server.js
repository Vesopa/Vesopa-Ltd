require('dotenv').config();

const path = require('path');
const express = require('express');
const compression = require('compression');
const cookieParser = require('cookie-parser');
const { createActivityLog } = require('./activity_log');

const config = require('./config');
const { assetVersions, staticCache } = require('./assets');
const { welsh } = require('./welsh-site');
const { pagesRouter } = require('./routes/pages');
const { formsRouter } = require('./routes/forms');
const { checkoutApiRouter } = require('./routes/checkout-api');
const { blogPagesRouter, LIVE } = require('./routes/blog-pages');
const { watchFeed } = require('./blog-feed');
const blogImages = require('./blog-images');
const { pool } = require('./db');
const { subscriptionsRouter } = require('./routes/subscriptions');
const { shopRouter } = require('./routes/shop');
const { payRouter } = require('./routes/pay');
const shop = require('./shop');
const subscriptions = require('./subscriptions');
const { adminRouter } = require('./admin');
const { verifyMail } = require('./mailer');
const plansStore = require('./plans-store');
const { plans: pricingPlans, list: planList } = plansStore;

const PORT = Number(process.env.PORT) || 5065;

const app = express();

// Behind nginx on the live server, so req.ip is the visitor rather than the
// proxy — the form rate limiter depends on that being true.
app.set('trust proxy', 1);

/*
 * One address for every page: www.vesopaepos.com moves to vesopaepos.com
 * (owner, 2026-11-19: Search Console had https://www.vesopaepos.com/ as an
 * "Alternate page with proper canonical"). A 301, so links and rankings move
 * with it; GET and HEAD only, so a form posted to the old name still works.
 */
app.use((req, res, next) => {
  const host = String(req.headers.host || '').toLowerCase();
  if (host.startsWith('www.') && (req.method === 'GET' || req.method === 'HEAD')) {
    return res.redirect(301, `https://${host.slice(4)}${req.originalUrl}`);
  }
  return next();
});

app.set('view engine', 'ejs');
app.set('views', path.join(__dirname, '..', 'views'));

app.use(compression());
// Welsh (2026-12-22): /cy/ and the pages under it, and the accounts of visitors
// who read in Welsh. Ahead of everything that reads the address. src/welsh-site.js.
app.use(welsh.middleware);
// 1 MB rather than 256 KB: a blog post body is a form field, and the editor
// caps it at 200 KB of HTML, which a 256 KB limit clips once images are pasted
// in as data URIs. File uploads do not come through here — multer streams
// multipart bodies to disk itself.
app.use(express.urlencoded({ extended: false, limit: '1mb' }));
// Stripe signs the exact bytes it sent: keep them for /webhooks/stripe.
app.use(express.json({ limit: '1mb', verify: (req, _res, buf) => { if (req.originalUrl === '/webhooks/stripe') req.rawBody = buf.toString('utf8'); } }));
app.use(cookieParser());

// The activity log: every form posted and every failure, written to
// logs/activity/*.jsonl and kept 30 days. See src/activity_log.js.
const activityLog = createActivityLog({
  service: 'vesopa_web',
  dir: process.env.ACTIVITY_LOG_DIR || path.join(__dirname, '..', 'logs', 'activity'),
});
app.use(activityLog.middleware({
  identify: (req) => ({
    app: 'web',
    actor: (req.admin && (req.admin.email || req.admin.username)) || (req.body && typeof req.body.email === 'string' ? req.body.email : null),
    actorType: req.admin ? 'admin' : 'visitor',
  }),
}));
activityLog.startMaintenance();

/**
 * A small set of headers the PHP site sent none of.
 * No CSP: the pages load jQuery, Owl Carousel, Font Awesome, PayPal
 * and Stripe from five different origins, and a policy written blind would
 * break the site rather than protect it. Worth doing deliberately, separately.
 */
app.use((req, res, next) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'SAMEORIGIN');
  res.setHeader('Referrer-Policy', 'strict-origin-when-cross-origin');
  // HSTS, but only on a request that actually arrived over TLS: sending it over
  // plain http is ignored by browsers by design, and sending it from a local
  // dev server would pin localhost to https in your browser for a year.
  if (req.secure) {
    res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
  }
  next();
});

/**
 * The origin to build absolute URLs from — og:image, og:url, canonical.
 *
 * Configured SITE_URL wins, because it is the canonical domain and the site
 * answers on two (vesopaepos.co.uk should point every share and every canonical
 * tag at the .com, not at whichever host the visitor happened to type).
 *
 * But it only wins if it names a host the outside world can reach. The live
 * server was deployed with SITE_URL still set to http://localhost:5065, which
 * every page then printed into its og:image and og:url. That is why link
 * previews stopped working: WhatsApp, Twitter and Facebook fetch og:image from
 * their own servers, and localhost there is *their* machine, so the fetch fails
 * and the preview falls back to a bare link. The tags were correct; the host in
 * them was unreachable.
 *
 * Falling back to the request's own origin means a missed environment variable
 * costs the canonical-domain preference and nothing else. Behind nginx that
 * needs X-Forwarded-Proto, which `trust proxy` above already honours — without
 * it every URL would come out http:// and Twitter rejects mixed-content images.
 */
const CONFIGURED_ORIGIN = (() => {
  try {
    const { hostname, origin } = new URL(config.SITE_URL);
    const local = hostname === 'localhost' || hostname === '127.0.0.1' || hostname === '::1';
    if (local) {
      console.warn(
        `[config] SITE_URL is ${config.SITE_URL}. Absolute URLs (link previews, ` +
          'canonical tags, sitemap) will use the incoming request host instead. ' +
          'Set SITE_URL=https://vesopaepos.com in .env on the live server.'
      );
      return null;
    }
    return origin;
  } catch {
    console.warn(`[config] SITE_URL is not a valid URL: ${config.SITE_URL}`);
    return null;
  }
})();

function originFor(req) {
  return CONFIGURED_ORIGIN || `${req.protocol}://${req.get('host')}`;
}

/**
 * Every local asset URL carries a hash of its own contents.
 *
 * Computed once at boot over public/, which is exactly when a deploy has
 * finished replacing the files and pm2 has restarted. See src/assets.js for why
 * a content hash and not a version number — and for why this site is the
 * cautionary tale: `?v=<%= APP_VERSION %>` was pasted onto some assets and not
 * others, and the constant behind it had not moved in a very long time.
 */
const assets = assetVersions(path.join(__dirname, '..', 'public'));

/**
 * Version every asset in every page, by filtering what the templates render.
 *
 * One place, rather than one `?v=` per `<link>` across twenty EJS files plus
 * every partial plus whatever gets added next year. A template author cannot
 * forget to do this, because there is nothing for them to do.
 *
 * Wrapping `res.render` rather than `res.send`: `render` is how every page here
 * is produced, and taking the callback form means Express hands back the HTML
 * instead of sending it — so the status code a route already set (a 401 on the
 * admin login, a 404 on the error page) is still the one that goes out.
 */
app.use((req, res, next) => {
  const render = res.render.bind(res);
  res.render = (view, options, callback) => {
    if (typeof options === 'function') {
      callback = options;
      options = {};
    }
    render(view, options || {}, (err, html) => {
      if (err) return callback ? callback(err) : next(err);
      const out = assets.rewrite(html);
      if (callback) return callback(null, out);
      // A page names every other URL on itself, so it must never be the stale
      // one. It is cheap and it is regenerated per request anyway.
      res.setHeader('Cache-Control', 'no-cache');
      res.send(out);
    });
  };
  next();
});

// Values every template can reach without each route passing them along.
app.use((req, res, next) => {
  res.locals.SITE_URL = originFor(req);
  res.locals.BACKOFFICE_URL = config.BACKOFFICE_URL;
  res.locals.CONTACT = config.CONTACT;
  res.locals.BRAND = config.BRAND;
  // Both shapes: PLANS is the ordered list the pricing cards iterate,
  // PRICING_PLANS is the keyed-by-term map the checkout page still indexes into.
  res.locals.PLANS = planList();
  res.locals.PRICING_PLANS = pricingPlans();
  // What every plan includes, and the per-month lines that attach on top of
  // whichever term a venue is on. Not plans: nobody buys a term of them, and
  // putting them in web_plans would land them in the checkout's period picker.
  res.locals.PLAN_INCLUDES = config.PLAN_INCLUDES;
  res.locals.ADD_ONS = config.ADD_ONS;
  res.locals.money = config.money;
  res.locals.APP_VERSION = config.APP_VERSION;

  /*
   * Each page is its own canonical and its own og:url by default.
   *
   * The header partial fell back to the site root for both, so /pricing,
   * /download and every blog post advertised themselves as copies of the home
   * page — which is an instruction to Google to drop them from the index, and
   * the reason a shared link to any inner page previewed as the home page.
   *
   * req.path, not originalUrl: the query string is where tracking parameters
   * live, and a canonical that varies per campaign is not a canonical. Pages
   * where a parameter genuinely selects different content (/checkout?period=)
   * pass their own ogUrl.
   *
   * Trailing slashes normalised so /pricing and /pricing/ agree on one address.
   */
  res.locals.ogUrl = req.path.length > 1 ? req.path.replace(/\/+$/, '') : '/';

  // The header shows "BackOffice" for everyone. The PHP swapped it for
  // "MyAccount" based on a cookie set by a login endpoint that no longer
  // exists — the back office is its own app on its own subdomain now.
  res.locals.accountUrl = config.BACKOFFICE_URL;
  res.locals.accountLabel = 'BackOffice';
  // The customer account on this site (2026-10-24): /account, signed in by an
  // emailed link or by paying on Dojo. The header shows "My account" either way.
  res.locals.accountEmail = shop.accountEmail(req);
  next();
});

app.get('/health', (_req, res) => res.json({ ok: true }));

/**
 * Everything in /app, before the general static mount so these headers win.
 *
 * The default is Content-Disposition: attachment, which states outright that
 * the response is a file to save. Without it the browser decides from the
 * content type, and the default for .exe — application/x-msdos-program — is a
 * legacy type that some scanners and proxies treat with more suspicion than a
 * plain binary stream. INLINE_TYPES below is the short list of exceptions.
 *
 * To be straight about the limits of this: it does not stop Chrome or
 * SmartScreen warning about an unsigned installer. That warning is about the
 * *file*, not the response — no header fixes it; a code-signing certificate
 * does, which is why /download now offers the Store build and nothing else.
 */
/**
 * The few things in /app that are documents rather than installers.
 *
 * Everything else keeps the forced attachment below. This is an allow-list and
 * not a MIME lookup on purpose: /admin/files accepts uploads into this
 * directory, and anything served inline is served from this origin. An SVG is
 * the obvious trap - an image everywhere else, a script document here - so it
 * is deliberately absent and downloads like an installer.
 *
 * PDFs are here because they get linked to rather than installed: a document
 * sent to a third party should open in their browser, not arrive as an unnamed
 * binary stream that their mail gateway has to form a view about.
 */
const INLINE_TYPES = {
  '.pdf': 'application/pdf',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
};

app.use(
  '/app',
  express.static(path.join(__dirname, '..', 'public', 'app'), {
    maxAge: '1d',
    index: false,
    setHeaders(res, filePath) {
      const name = path.basename(filePath);
      const inlineType = INLINE_TYPES[path.extname(name).toLowerCase()];

      // Both forms: the quoted one for older clients, filename* (RFC 5987) so
      // spaces and any non-ASCII survive intact. "Vesopa EPOS.apk" would
      // otherwise arrive as "Vesopa" on a strict client.
      res.setHeader(
        'Content-Disposition',
        `${inlineType ? 'inline' : 'attachment'}; ` +
          `filename="${name.replace(/["\\]/g, '')}"; ` +
          `filename*=UTF-8''${encodeURIComponent(name)}`
      );
      res.setHeader('Content-Type', inlineType || 'application/octet-stream');
    },
  })
);

// Long cache for fingerprint-free assets is wrong (a logo swap would take a
// year to reach anyone), so: a day, revalidated.
app.use(
  express.static(path.join(__dirname, '..', 'public'), {
    // A day for anything asked for without a version — a logo swapped under the
    // same name still reaches people by tomorrow. A request carrying ?v= is a
    // URL that cannot change its contents, so `staticCache` gives it a year.
    maxAge: '1d',
    etag: true,
    setHeaders: staticCache,
    // /pricing must never be shadowed by a stray pricing.html.
    extensions: false,
    index: false,
    // Express ignores dotfiles by default, which would 404 the domain
    // verification files (.well-known/microsoft-identity-association.json,
    // apple-app-site-association, ACME challenges, ...) this directory holds.
    dotfiles: 'allow',
  })
);

// Mounted at /api, not /api/paypal: the router now carries Stripe as well, and
// each route names its own provider. The PayPal paths it serves are unchanged.
// Subscriptions first: it owns /api/subs, which the checkout API would otherwise see.
app.use('/', payRouter);
app.use('/', subscriptionsRouter);
app.use('/', shopRouter);
app.use('/api', checkoutApiRouter);
app.use('/admin', adminRouter);
app.use('/', formsRouter);
app.use('/', blogPagesRouter);
app.use('/', pagesRouter);

// ---- 404 ------------------------------------------------------------------

app.use((req, res) => {
  if (req.path.startsWith('/api/')) {
    return res.status(404).json({ error: 'Not found' });
  }
  res.status(404).render('error', {
    title: 'Vesopa EPOS | Page Not Found',
    heading: 'That page is not here',
    brief:
      "There is nothing at this address. It may have moved, or the link may be out of date — the home page has everything, and support will point you the right way.",
  });
});

// ---- Errors ---------------------------------------------------------------

app.use((err, req, res, _next) => {
  console.error('[error]', req.method, req.originalUrl, err);
  if (res.headersSent) return;

  if (req.path.startsWith('/api/')) {
    return res.status(500).json({ error: 'Something went wrong' });
  }
  // Deliberately vague. The PHP printed the raw MySQL error, and the support
  // phone number, straight into the page on any database failure.
  res.status(500).render('error', {
    title: 'Vesopa EPOS | Something Went Wrong',
    heading: 'Something Went Wrong',
    brief:
      'Sorry — we hit a problem handling that. Please try again in a moment, or <a href="/help">contact support</a> if it keeps happening.',
  });
});

// Trial activations, reminders, first charges, renewals and retries, every 5 minutes.
subscriptions.start();
// Hardware orders paid on Dojo whose customer never came back, every 5 minutes.
shop.start();

app.listen(PORT, () => {
  console.log(`vesopaepos.com listening on http://localhost:${PORT}`);
  // Not awaited: the site serves fine without mail, and the result is a log
  // line rather than something a request path depends on.
  verifyMail();
  // Loads the pricing table from web_plans and keeps it fresh. Until the first
  // load returns, the hardcoded table in config.js is what renders — so a slow
  // database at boot delays correct prices rather than serving none.
  plansStore.start();
  blogImages.warm(pool, LIVE).catch((e) => console.error('[blog-images] warm-up:', e.message));
  // Tells the RSS hub (and through it Google) when the blog changes. The live
  // site only; BLOG_FEED_PING=0 switches it off.
  if (process.env.NODE_ENV === 'production' && process.env.BLOG_FEED_PING !== '0') {
    watchFeed({ pool, live: LIVE, site: CONFIGURED_ORIGIN || 'https://vesopaepos.com' });
  }
});
