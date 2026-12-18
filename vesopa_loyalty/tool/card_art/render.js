#!/usr/bin/env node
// Draw a venue's members' card artwork in every size the card needs.
//
//   node vesopa_loyalty/tool/card_art/render.js PontardaweRFC            every design (to choose from)
//   node vesopa_loyalty/tool/card_art/render.js PontardaweRFC heritage   one design
//   node vesopa_loyalty/tool/card_art/render.js PontardaweRFC floodlights red   one style of it
//
// Reads <venue>/venue.json (colours, tagline, card_design) and the crest at
// <venue>/brand/crest.png, and writes <venue>/store/wallet/designs/<design>/:
//
//   apple/strip.png, strip@2x.png, strip@3x.png   Apple Wallet strip (eventTicket, 375x98 pt)
//   google/hero.png                               Google Wallet hero image (1032x336)
//   app/banner.png                                the top of the card in the app (1200x440)
//   watch/banner.png                              Apple Watch app card (410x160)
//   wear/banner.png                               Wear OS card (450x170)
//   tiers/<tier>/...                              Heritage only: the same per membership tier
//
// A design with colour styles (Floodlights) writes one folder per style,
// designs/<design>/<style>/, and each style also gets everything else a card
// needs in that colour, so it can ship as it is:
//
//   apple/icon.png @2x @3x     Wallet icon (29 pt): the crest on the card colour
//   apple/logo.png @2x @3x     Wallet logo (50 pt high): the crest on nothing
//   google/logo.png            Google programme logo (660x660, shown in a circle)
//   google/banner.png          Google image module (1860x620)
//   pass-colours.json          background, text and label colours for the pass
//
// The art is drawn in SVG (designs.js) and photographed by the installed Chrome
// in headless mode at exactly each size, so every size is sharp: nothing is
// scaled from another. Needs Chrome (or Edge) and Python with Pillow (to trim
// the crest's empty border).
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const { DESIGNS, DEFAULT_TIERS } = require('./designs');

const ROOT = path.resolve(__dirname, '..', '..', '..');

const SIZES = [
  // [folder, file, w, h, crestScale (of height), crest centre from the right (x height)]
  ['apple', 'strip.png', 375, 98, 0.86, 0.62],
  ['apple', 'strip@2x.png', 750, 196, 0.86, 0.62],
  ['apple', 'strip@3x.png', 1125, 294, 0.86, 0.62],
  ['google', 'hero.png', 1032, 336, 0.8, 0.6],
  ['google', 'banner.png', 1860, 620, 0.74, 0.6, 'styled'],
  ['app', 'banner.png', 1200, 440, 0.74, 0.62],
  ['watch', 'banner.png', 410, 160, 0.78, 0.6],
  ['wear', 'banner.png', 450, 170, 0.74, 1.32],
];

function browser() {
  const candidates = [
    process.env.CHROME_PATH,
    'C:/Program Files/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/opt/pw-browsers/chromium',
  ].filter(Boolean);
  const found = candidates.find((p) => fs.existsSync(p));
  if (!found) throw new Error('No Chrome or Edge found; set CHROME_PATH');
  return found;
}

/** The crest with its empty border trimmed, as a data URI, and its w/h ratio. */
function trimmedCrest(venueDir, tmp) {
  const src = path.join(venueDir, 'brand', 'crest.png');
  const out = path.join(tmp, 'crest-trim.png');
  const py = `import sys\nfrom PIL import Image\nim=Image.open(sys.argv[1]).convert('RGBA')\nim=im.crop(im.getbbox())\nim.save(sys.argv[2])\nprint(im.width/im.height)`;
  const ratio = Number(execFileSync('python', ['-I', '-c', py, src, out]).toString().trim());
  return { uri: 'data:image/png;base64,' + fs.readFileSync(out).toString('base64'), ratio };
}

function shoot(chrome, svg, w, h, file, tmp) {
  const font = path.join(ROOT, 'PontardaweRFC', 'website', 'src', 'fonts', 'Oswald-Bold.ttf').replace(/\\/g, '/');
  const html = `<!doctype html><html><head><style>
    @font-face{font-family:Oswald;src:url("file:///${font}");font-weight:700}
    html,body{margin:0;padding:0;background:transparent;overflow:hidden}
    svg{display:block}</style></head><body>${svg}</body></html>`;
  const page = path.join(tmp, `page-${w}x${h}.html`);
  fs.writeFileSync(page, html);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  execFileSync(
    chrome,
    [
      '--headless=new',
      '--disable-gpu',
      '--hide-scrollbars',
      '--allow-file-access-from-files',
      '--default-background-color=00000000',
      '--force-device-scale-factor=1',
      '--virtual-time-budget=2000',
      `--window-size=${w},${h}`,
      `--screenshot=${file}`,
      'file:///' + page.replace(/\\/g, '/'),
    ],
    { stdio: 'ignore' }
  );
  if (!fs.existsSync(file)) throw new Error('Chrome wrote nothing for ' + file);
}

/** The crest alone, centred on a square of colour (or on nothing). */
function crestSquare(crest, w, h, fill, scale) {
  const ch = h * scale;
  const cw = ch * crest.ratio;
  const bg = fill ? `<rect width="${w}" height="${h}" fill="${fill}"/>` : '';
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">${bg}<image href="${crest.uri}" x="${(w - cw) / 2}" y="${(h - ch) / 2}" width="${cw}" height="${ch}"/></svg>`;
}

/** The small pictures every style needs besides the artwork. */
function extras(chrome, crest, dir, bg, tmp) {
  const out = [];
  for (const [n, suffix] of [[1, ''], [2, '@2x'], [3, '@3x']]) {
    // Icon: 38 pt square (HIG, Wallet, Icon) in the card colour, the crest
    // filling most of it. Wallet rounds the corners itself.
    out.push([crestSquare(crest, 38 * n, 38 * n, bg, 0.86), 38 * n, 38 * n, path.join(dir, 'apple', `icon${suffix}.png`)]);
    // Logo: the crest on nothing, 50 pt high (Apple allows up to 160x50).
    const lw = Math.ceil(50 * n * crest.ratio);
    out.push([crestSquare(crest, lw, 50 * n, null, 1), lw, 50 * n, path.join(dir, 'apple', `logo${suffix}.png`)]);
    // Primary logo, on poster passes (iOS 27): 30 pt high, 30 to 126 wide.
    const pw = Math.max(30 * n, Math.ceil(30 * n * crest.ratio));
    out.push([crestSquare(crest, pw, 30 * n, null, 1), pw, 30 * n, path.join(dir, 'apple', `primaryLogo${suffix}.png`)]);
  }
  // Google draws the programme logo in a circle on the card colour: the crest
  // inside the circle, on that same colour, so the two run together.
  out.push([crestSquare(crest, 660, 660, bg, 0.66), 660, 660, path.join(dir, 'google', 'logo.png')]);
  for (const [svg, w, h, file] of out) {
    shoot(chrome, svg, w, h, file, tmp);
    console.log(path.relative(ROOT, file));
  }
}

function main() {
  const [venue, only, onlyStyle] = process.argv.slice(2);
  if (!venue) {
    console.error('usage: render.js <VenueFolder> [design]');
    process.exit(2);
  }
  const venueDir = path.join(ROOT, venue);
  const cfg = JSON.parse(fs.readFileSync(path.join(venueDir, 'venue.json'), 'utf8'));
  const design = cfg.card_design || {};
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'card-art-'));
  const chrome = browser();
  const crest = trimmedCrest(venueDir, tmp);
  const year = design.year || ((cfg.tagline || '').match(/\b(1[89]\d\d|20\d\d)\b/) || [])[1] || '';
  const colours = { ...cfg.colours, ...(design.colours || {}) };
  const tiers = { ...DEFAULT_TIERS, ...(design.tiers || {}) };
  const outRoot = path.join(venueDir, 'store', 'wallet', 'designs');
  const names = only ? [only] : Object.keys(DESIGNS);

  for (const name of names) {
    const d = DESIGNS[name];
    if (!d) throw new Error('No design ' + name + '; have ' + Object.keys(DESIGNS).join(', '));
    const variants = [];
    if (d.styles) {
      for (const style of Object.keys(d.styles)) {
        if (onlyStyle && style !== onlyStyle) continue;
        variants.push({ dir: path.join(outRoot, name, style), tier: null, style });
      }
    } else variants.push({ dir: path.join(outRoot, name), tier: null });
    if (name === 'heritage') {
      for (const [key, tier] of Object.entries(tiers)) variants.push({ dir: path.join(outRoot, name, 'tiers', key), tier });
    }
    for (const v of variants) {
      for (const [folder, file, w, h, crestScale = 0.8, crestRight = 0.6, only] of d.sizes || SIZES) {
        // Tiers need only the pictures that change per member.
        if (v.tier && !(folder === 'apple' || folder === 'app' || folder === 'google')) continue;
        if (only === 'styled' && !v.style) continue;
        const ctx = {
          w,
          h,
          nfc: !!d.nfc && (folder === 'apple' || folder === 'google'),
          c: colours,
          crest: crest.uri,
          crestRatio: crest.ratio,
          crestScale,
          crestRight: h * crestRight,
          year,
          tier: v.tier,
          style: v.style,
        };
        const out = path.join(v.dir, folder, file);
        shoot(chrome, d.draw(ctx), w, h, out, tmp);
        console.log(path.relative(ROOT, out));
      }
      if (v.style) {
        const pc = d.styles[v.style].make(colours);
        extras(chrome, crest, v.dir, pc.bg, tmp);
        fs.writeFileSync(
          path.join(v.dir, 'pass-colours.json'),
          JSON.stringify(
            { design: name, style: v.style, name: `${d.name} · ${d.styles[v.style].name}`, backgroundColor: pc.bg, foregroundColor: pc.fg, labelColor: pc.label },
            null,
            2
          ) + '\n'
        );
      }
    }
    if (d.styles) continue;
    fs.writeFileSync(
      path.join(outRoot, name, 'pass-colours.json'),
      JSON.stringify(
        {
          design: name,
          name: d.name,
          backgroundColor: d.pass.bg || colours.deep,
          foregroundColor: d.pass.fg,
          labelColor: d.pass.label || '#c9ccd1',
        },
        null,
        2
      ) + '\n'
    );
  }
  fs.rmSync(tmp, { recursive: true, force: true });
}

main();
