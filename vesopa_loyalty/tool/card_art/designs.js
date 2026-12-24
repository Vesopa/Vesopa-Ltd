// Members' card artwork, drawn in code (SVG) for any venue.
//
// Every picture here is original vector art made from the venue's own colours
// (venue.json `colours`, `card_design`). The only picture that is not drawn is
// the venue's crest, placed exactly as the venue supplied it (owner's standing
// rule: never redraw or generate a club crest).
//
// Each design is a function (ctx) -> SVG markup for a canvas of ctx.w x ctx.h.
// The same design draws every size the card needs (Apple strip, Google hero,
// the in-app card, the watch faces): layouts are proportional, and the left
// part stays calm because Wallet writes the points or the member's name there.
'use strict';

/** Small seeded random number generator, so every run draws the same art. */
function rng(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const f = (n) => Math.round(n * 100) / 100;

/** A smooth ridge: y at any x, and the path closed to the bottom. */
function ridgeY(w, base, amp, seed, waves = 3) {
  const r = rng(seed);
  const ph = [r() * 6.28, r() * 6.28, r() * 6.28];
  const fr = [waves * (0.7 + r() * 0.5), waves * (1.7 + r()), waves * (4 + r() * 2)];
  return (x) => {
    const u = x / w;
    return base - amp * (0.6 * Math.sin(u * fr[0] + ph[0]) + 0.28 * Math.sin(u * fr[1] + ph[1]) + 0.12 * Math.sin(u * fr[2] + ph[2]));
  };
}

function ridge(w, h, base, amp, seed, waves = 3) {
  const y = ridgeY(w, base, amp, seed, waves);
  const step = w / 120;
  const pts = [];
  for (let x = -step; x <= w + step; x += step) pts.push(`${f(x)},${f(y(x))}`);
  return `M${f(-step)},${h + 2} L${pts.join(' L')} L${f(w + step)},${h + 2} Z`;
}

/** The crest, untouched, with a soft glow and shadow behind it. */
function crest(ctx, cx, cy, height, glow) {
  const hgt = height;
  const wid = hgt * ctx.crestRatio;
  const x = cx - wid / 2;
  const y = cy - hgt / 2;
  return `
  <g>
    <ellipse cx="${f(cx)}" cy="${f(cy)}" rx="${f(wid * 0.95)}" ry="${f(hgt * 0.62)}" fill="url(#crestGlow)" opacity="${glow}"/>
    <image href="${ctx.crest}" x="${f(x + hgt * 0.02)}" y="${f(y + hgt * 0.04)}" width="${f(wid)}" height="${f(hgt)}" opacity="0.55" filter="url(#crestShadow)"/>
    <image href="${ctx.crest}" x="${f(x)}" y="${f(y)}" width="${f(wid)}" height="${f(hgt)}"/>
  </g>`;
}

function commonDefs(ctx, glowColour) {
  const s = ctx.h / 300;
  return `
    <radialGradient id="crestGlow">
      <stop offset="0" stop-color="${glowColour}" stop-opacity="0.85"/>
      <stop offset="0.5" stop-color="${glowColour}" stop-opacity="0.25"/>
      <stop offset="1" stop-color="${glowColour}" stop-opacity="0"/>
    </radialGradient>
    <filter id="crestShadow" x="-30%" y="-30%" width="160%" height="160%">
      <feColorMatrix type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 1 0"/>
      <feGaussianBlur stdDeviation="${f(10 * s)}"/>
    </filter>
    <filter id="grain" x="0" y="0" width="100%" height="100%">
      <feTurbulence type="fractalNoise" baseFrequency="${f(0.9 / Math.max(1, s * 0.6))}" numOctaves="2" seed="7"/>
      <feColorMatrix type="saturate" values="0"/>
      <feComponentTransfer><feFuncA type="table" tableValues="0 0.06"/></feComponentTransfer>
    </filter>`;
}

/** Calm, darker left side where Wallet writes the number or the name. */
function readingShade(ctx, strength = 0.55, reach = 0.55) {
  return `
    <linearGradient id="shade" x1="0" x2="1" y1="0" y2="0">
      <stop offset="0" stop-color="#000" stop-opacity="${strength}"/>
      <stop offset="${reach}" stop-color="#000" stop-opacity="0"/>
    </linearGradient>`;
}

// ---------------------------------------------------------------------------
// A. Floodlights: a night match. Valley hills, floodlight towers and their
// beams, the posts, a striped pitch, the crest glowing over it.
//
// Drawn in one of several colour styles (FLOOD_STYLES). Whatever the style,
// the picture fades into the card's own background colour along its top and
// bottom edges and on the left, so the strip melts into the pass above and
// below it (the owner, 2026-12-17: "top and bottom section must match the
// colours blending the passes") and Wallet's text sits on calm colour.

/** Mix two #rrggbb colours: t=0 gives a, t=1 gives b. */
function mix(a, b, t) {
  const p = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
  const [x, y] = [p(a), p(b)];
  return '#' + x.map((v, i) => Math.round(v + (y[i] - v) * t).toString(16).padStart(2, '0')).join('');
}

/**
 * The colour styles. Each is built from the venue's colours (venue.json
 * `colours`: background, deep, glow) so another club gets its own.
 *   bg     the pass background; the art fades into it
 *   fg     the pass text colour; label the pass label colour
 *   light  true for a pale card: silhouettes go dark on mist
 */
const FLOOD_STYLES = {
  red: {
    name: 'Club Red',
    line: "The club's own red: a floodlit night in red, fading into a red card.",
    make: (c) => ({
      bg: c.background, fg: '#ffffff', label: '#ffd0d0',
      skyMid: mix(c.background, '#000000', 0.45), horizon: c.glow,
      far: mix(c.background, '#000000', 0.38), near: mix(c.background, '#000000', 0.55),
      stand: mix(c.background, '#000000', 0.7), pitchTop: mix(c.background, '#000000', 0.5), pitchBot: c.background,
      haze: '#ff5a3c', hazeOpacity: 0.4, beam: '#fff4dc', beamOpacity: 0.32, stars: 0.5, posts: '#ffffff', rim: '#ffd27a',
      towerBody: mix(c.background, '#000000', 0.8), lamp: '#fff8e6', glowColour: '#ffd27a', shade: 0.55,
      pitchA: mix('#1f6b3a', c.background, 0.3), pitchB: mix('#2c8549', c.background, 0.3),
    }),
  },
  maroon: {
    name: 'Maroon Night',
    line: 'The club’s deep maroon: a quiet night match, the floodlights the brightest thing on the card.',
    make: (c) => ({
      bg: c.deep, fg: '#ffffff', label: '#f2b8b8',
      skyMid: mix(c.deep, '#000000', 0.55), horizon: mix(c.deep, c.glow, 0.55),
      far: mix(c.deep, '#000000', 0.3), near: mix(c.deep, '#000000', 0.55),
      stand: mix(c.deep, '#000000', 0.7), pitchTop: mix(c.deep, c.background, 0.25), pitchBot: c.deep,
      haze: c.glow, hazeOpacity: 0.45, beam: '#fff4dc', beamOpacity: 0.34, stars: 0.65, posts: '#ffffff', rim: c.glow,
      towerBody: mix(c.deep, '#000000', 0.75), lamp: '#fff8e6', glowColour: c.glow, shade: 0.6,
      pitchA: mix('#1c5f34', c.deep, 0.3), pitchB: mix('#277a43', c.deep, 0.3),
    }),
  },
  black: {
    name: 'Blackout',
    line: 'Black, like the third hoop: white floodlights and a red glow on the pitch.',
    make: (c) => ({
      bg: '#0e0d0f', fg: '#ffffff', label: '#e8a3a3',
      skyMid: '#060507', horizon: mix('#0e0d0f', c.glow, 0.35),
      far: '#18161a', near: '#0b0a0c',
      stand: '#050405', pitchTop: mix('#0e0d0f', c.glow, 0.12), pitchBot: '#0e0d0f',
      haze: c.glow, hazeOpacity: 0.5, beam: '#ffffff', beamOpacity: 0.28, stars: 0.75, posts: '#ffffff', rim: c.glow,
      towerBody: '#040304', lamp: '#ffffff', glowColour: c.glow, shade: 0.6,
      pitchA: '#17502c', pitchB: '#1f6a3a',
    }),
  },
  white: {
    name: 'Matchday White',
    line: 'The white hoop: floodlights through evening mist on a white card, maroon writing.',
    make: (c) => ({
      bg: '#f5f2ed', fg: c.deep, label: c.background, light: true,
      skyMid: '#e9e0da', horizon: mix('#f5f2ed', c.glow, 0.22),
      far: mix('#f5f2ed', c.deep, 0.18), near: mix('#f5f2ed', c.deep, 0.34),
      stand: mix('#f5f2ed', c.deep, 0.42), pitchTop: mix('#f5f2ed', c.deep, 0.14), pitchBot: '#f5f2ed',
      haze: c.glow, hazeOpacity: 0.22, beam: '#ffffff', beamOpacity: 0.85, stars: 0, posts: c.deep, rim: c.glow,
      towerBody: mix(c.deep, '#000000', 0.2), lamp: '#fffdf6', glowColour: '#ffffff', shade: 0.75,
      pitchA: '#7fbf8c', pitchB: '#93cc9e',
    }),
  },
};

function floodlights(ctx) {
  const { w, h } = ctx;
  const p = (FLOOD_STYLES[ctx.style] || FLOOD_STYLES.maroon).make(ctx.c);
  const r = rng(11);
  const s = h / 300;
  let stars = '';
  if (p.stars) {
    for (let i = 0; i < Math.round(w / 9); i++) {
      const x = r() * w;
      const y = h * 0.12 + r() * h * 0.36;
      stars += `<circle cx="${f(x)}" cy="${f(y)}" r="${f((0.4 + r() * 1.1) * s)}" fill="#fff" opacity="${f((0.15 + r() * 0.5) * p.stars)}"/>`;
    }
  }
  const pitchTop = h * 0.72;
  // Mown stripes in perspective, fanning from a far vanishing point.
  let stripes = '';
  const vx = w * 0.7;
  const n = 18;
  const stripe = p.light ? '#ffffff' : '#ffffff';
  for (let i = -n; i < n; i += 2) {
    const x1 = vx + (i / n) * w * 0.7;
    const x2 = vx + ((i + 1) / n) * w * 0.7;
    const X1 = vx + (i / n) * w * 3.2;
    const X2 = vx + ((i + 1) / n) * w * 3.2;
    stripes += `<path d="M${f(x1)},${f(pitchTop)} L${f(x2)},${f(pitchTop)} L${f(X2)},${f(h)} L${f(X1)},${f(h)} Z" fill="${stripe}" opacity="${p.light ? 0.35 : 0.05}"/>`;
  }
  const tower = (x, top, lean) => {
    const headW = 34 * s;
    const headH = 16 * s;
    let lamps = '';
    for (let i = 0; i < 4; i++)
      for (let j = 0; j < 2; j++)
        lamps += `<circle cx="${f(x - headW / 2 + headW * (i + 0.5) / 4)}" cy="${f(top + headH * (j + 0.5) / 2)}" r="${f(2.6 * s)}" fill="${p.lamp}"/>`;
    return `
      <polygon points="${f(x - headW * 0.5)},${f(top + headH)} ${f(x + headW * 0.5)},${f(top + headH)} ${f(x + lean + w * 0.12)},${f(h)} ${f(x + lean - w * 0.16)},${f(h)}" fill="url(#beam)"/>
      <rect x="${f(x - 2 * s)}" y="${f(top + headH)}" width="${f(4 * s)}" height="${f(h - top)}" fill="${p.towerBody}"/>
      <rect x="${f(x - headW / 2 - 2 * s)}" y="${f(top - 2 * s)}" width="${f(headW + 4 * s)}" height="${f(headH + 4 * s)}" rx="${f(2 * s)}" fill="${p.towerBody}"/>
      ${lamps}
      <circle cx="${f(x)}" cy="${f(top + headH / 2)}" r="${f(70 * s)}" fill="url(#lampGlow)"/>`;
  };
  // A small covered stand across the pitch, its roof edge lit.
  const stand = (x0, x1) => {
    const top = pitchTop - h * 0.16;
    let seats = '';
    for (let x = x0 + 6 * s; x < x1 - 4 * s; x += 7 * s)
      seats += `<circle cx="${f(x)}" cy="${f(pitchTop - h * 0.05 - (r() * 3 * s))}" r="${f(1.6 * s)}" fill="${p.light ? '#ffffff' : '#ffffff'}" opacity="${f(0.05 + r() * 0.12)}"/>`;
    return `<path d="M${f(x0)},${f(pitchTop)} L${f(x0)},${f(top + 6 * s)} L${f(x0 + 8 * s)},${f(top)} L${f(x1 - 8 * s)},${f(top)} L${f(x1)},${f(top + 6 * s)} L${f(x1)},${f(pitchTop)} Z" fill="${p.stand}"/>
      <line x1="${f(x0 + 8 * s)}" y1="${f(top)}" x2="${f(x1 - 8 * s)}" y2="${f(top)}" stroke="${p.rim}" stroke-opacity="0.85" stroke-width="${f(1.4 * s)}"/>${seats}`;
  };
  // Posts: two uprights and the crossbar, with their pads.
  const px = w * 0.58;
  const pw = 46 * s;
  const pt = h * 0.12;
  const cb = h * 0.5;
  const posts = `
    <g stroke="${p.posts}" stroke-linecap="round" opacity="0.92">
      <line x1="${f(px - pw)}" y1="${f(pt)}" x2="${f(px - pw)}" y2="${f(pitchTop + 6 * s)}" stroke-width="${f(3.2 * s)}"/>
      <line x1="${f(px + pw)}" y1="${f(pt + 6 * s)}" x2="${f(px + pw)}" y2="${f(pitchTop + 6 * s)}" stroke-width="${f(3.2 * s)}"/>
      <line x1="${f(px - pw)}" y1="${f(cb)}" x2="${f(px + pw)}" y2="${f(cb)}" stroke-width="${f(3 * s)}"/>
    </g>
    <g fill="${ctx.c.glow}" opacity="0.95">
      <rect x="${f(px - pw - 4 * s)}" y="${f(pitchTop - 24 * s)}" width="${f(8 * s)}" height="${f(30 * s)}" rx="${f(1.5 * s)}"/>
      <rect x="${f(px + pw - 4 * s)}" y="${f(pitchTop - 24 * s)}" width="${f(8 * s)}" height="${f(30 * s)}" rx="${f(1.5 * s)}"/>
    </g>`;
  // The edges: how far the card colour reaches into the picture. Short, wide
  // pictures (the Apple strip) fade less, so the scene still reads.
  const top = h / w > 0.3 ? 0.3 : 0.26;
  const bottom = h / w > 0.3 ? 0.2 : 0.16;
  // The crest a little smaller than on the other designs, so its shadow never
  // reaches the edges that must stay the card's exact colour.
  const cs = ctx.crestScale * 0.9;
  return `
  <svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">
    <defs>
      ${commonDefs(ctx, p.glowColour)}
      <linearGradient id="sky" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="${p.bg}"/>
        <stop offset="0.38" stop-color="${p.skyMid}"/>
        <stop offset="0.7" stop-color="${p.horizon}"/>
        <stop offset="1" stop-color="${p.pitchBot}"/>
      </linearGradient>
      <linearGradient id="beam" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="${p.beam}" stop-opacity="${p.beamOpacity}"/>
        <stop offset="1" stop-color="${p.beam}" stop-opacity="0"/>
      </linearGradient>
      <radialGradient id="lampGlow">
        <stop offset="0" stop-color="${p.light ? '#ffffff' : '#fff2d6'}" stop-opacity="${p.light ? 0.9 : 0.55}"/>
        <stop offset="1" stop-color="${p.light ? '#ffffff' : '#fff2d6'}" stop-opacity="0"/>
      </radialGradient>
      <linearGradient id="pitch" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="${p.pitchTop}"/>
        <stop offset="1" stop-color="${p.pitchBot}"/>
      </linearGradient>
      <radialGradient id="haze" cx="0.62" cy="0.74" r="0.5">
        <stop offset="0" stop-color="${p.haze}" stop-opacity="${p.hazeOpacity}"/>
        <stop offset="1" stop-color="${p.haze}" stop-opacity="0"/>
      </radialGradient>
      <linearGradient id="edgeTop" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="${p.bg}" stop-opacity="1"/>
        <stop offset="${f(top * 0.35)}" stop-color="${p.bg}" stop-opacity="0.85"/>
        <stop offset="${top}" stop-color="${p.bg}" stop-opacity="0"/>
        <stop offset="${1 - bottom}" stop-color="${p.bg}" stop-opacity="0"/>
        <stop offset="${f(1 - bottom * 0.35)}" stop-color="${p.bg}" stop-opacity="0.85"/>
        <stop offset="1" stop-color="${p.bg}" stop-opacity="1"/>
      </linearGradient>
      <linearGradient id="middleFade" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="#000"/><stop offset="${top}" stop-color="#fff"/>
        <stop offset="${1 - bottom}" stop-color="#fff"/><stop offset="1" stop-color="#000"/>
      </linearGradient>
      <mask id="middle"><rect width="${w}" height="${h}" fill="url(#middleFade)"/></mask>
      <linearGradient id="edgeLeft" x1="0" x2="1" y1="0" y2="0">
        <stop offset="0" stop-color="${p.bg}" stop-opacity="${p.shade}"/>
        <stop offset="0.22" stop-color="${p.bg}" stop-opacity="${f(p.shade * 0.6)}"/>
        <stop offset="0.46" stop-color="${p.bg}" stop-opacity="0"/>
      </linearGradient>
    </defs>
    <rect width="${w}" height="${h}" fill="url(#sky)"/>
    ${stars}
    <path d="${ridge(w, h, h * 0.52, h * 0.13, 3, 2.2)}" fill="${p.far}" opacity="0.9" stroke="${p.rim}" stroke-opacity="${p.light ? 0.25 : 0.22}" stroke-width="${f(1 * s)}"/>
    <path d="${ridge(w, h, h * 0.62, h * 0.09, 8, 3)}" fill="${p.near}" stroke="${p.rim}" stroke-opacity="${p.light ? 0.3 : 0.35}" stroke-width="${f(1.2 * s)}"/>
    ${stand(w * 0.04, w * 0.36)}
    <rect x="0" y="${f(pitchTop)}" width="${w}" height="${f(h - pitchTop)}" fill="url(#pitch)"/>
    ${stripes}
    <line x1="0" y1="${f(pitchTop)}" x2="${w}" y2="${f(pitchTop)}" stroke="${p.light ? p.fg : '#ffffff'}" stroke-opacity="${p.light ? 0.25 : 0.18}" stroke-width="${f(1.2 * s)}"/>
    <rect width="${w}" height="${h}" fill="url(#haze)"/>
    ${tower(w * 0.44, h * 0.13, -w * 0.03)}
    ${tower(w * 0.985, h * 0.1, -w * 0.08)}
    ${posts}
    <ellipse cx="${f(w - ctx.crestRight)}" cy="${f(h * 0.5)}" rx="${f(h * cs * ctx.crestRatio * 0.95)}" ry="${f(h * cs * 0.62)}" fill="url(#crestGlow)" opacity="${p.light ? 0.3 : 0.9}"/>
    <rect width="${w}" height="${h}" fill="url(#edgeTop)"/>
    <rect width="${w}" height="${h}" fill="url(#edgeLeft)"/>
    <g mask="url(#middle)"><rect width="${w}" height="${h}" filter="url(#grain)" opacity="${p.light ? 0.5 : 1}"/></g>
    ${crest(ctx, w - ctx.crestRight, h * 0.5, h * cs, 0)}
  </svg>`;
}

/**
 * The contactless symbol on a round badge: the wallet cards can be held to
 * the bar's reader as well as scanned (owner, 2026-12-17: "the NFC wireless
 * icon there so that people can understand"). Four arcs, as on a bank card.
 */
function nfcBadge(cx, cy, r, ring, ink) {
  // The contactless mark (EMV style): four concentric arcs, evenly spaced,
  // thick with round ends, centred in the badge.
  const size = r * 0.71;
  const sw = size * 0.135;
  const half = (Math.PI / 180) * 50;
  const radii = [0.25, 0.5, 0.75, 1.0].map((k) => k * size);
  const ox = cx - (radii[0] * Math.cos(half) + radii[3]) / 2 - 0.02 * size;
  const arcs = radii
    .map((rr) => {
      const x0 = ox + rr * Math.cos(-half);
      const y0 = cy + rr * Math.sin(-half);
      const x1 = ox + rr * Math.cos(half);
      const y1 = cy + rr * Math.sin(half);
      return `<path d="M${f(x0)},${f(y0)} A${f(rr)},${f(rr)} 0 0 1 ${f(x1)},${f(y1)}" fill="none" stroke="${ink}" stroke-width="${f(sw)}" stroke-linecap="round"/>`;
    })
    .join('');
  return `<g>
    <circle cx="${f(cx)}" cy="${f(cy + r * 0.05)}" r="${f(r * 1.01)}" fill="#000" opacity="0.18"/>
    <circle cx="${f(cx)}" cy="${f(cy)}" r="${f(r)}" fill="${ring}"/>
    ${arcs}
  </g>`;
}

// ---------------------------------------------------------------------------
// P. Matchday poster: the full-card picture for Apple's poster passes
// (iOS 27 `posterGeneric`), the in-app card and the watch cards. A bold flat
// illustration, like Apple's own loyalty and membership examples (the owner,
// 2026-12-17: "heavy graphics like the above design"): a rugby ball flying
// over the posts under two floodlight towers, the crowd in the stands, a
// striped pitch, confetti.
//
// Laid out on Apple's 4:5 poster artwork (358x448 pt). Wallet writes over it
// and a material strip covers its foot, so the picture leaves room:
//   top 13%      the logo and the POINTS header: calm, the card colour
//   55% to 78%   the barcode sits over the pitch
//   bottom 22%   the member's name and the footer: solid card colour
// The top and bottom edges are the card's exact colour, so it blends into
// the pass (same colour styles as Floodlights, FLOOD_STYLES).
function poster(ctx) {
  const { w, h } = ctx;
  const p = (FLOOD_STYLES[ctx.style] || FLOOD_STYLES.maroon).make(ctx.c);
  const u = w / 375; // drawing unit: one point on a 375 pt wide card
  const X = (fx) => f(fx * w);
  const Y = (fy) => f(fy * h);
  const r = rng(5);
  const ink = p.light ? mix(ctx.c.deep, '#000000', 0.35) : mix(p.bg, '#000000', 0.7);
  const gold = '#ffcf4a';
  const glow = ctx.c.glow;
  const sw = (n) => f(n * u);

  // Sunburst behind the posts.
  let rays = '';
  const cx = 0.5 * w;
  const cy = 0.6 * h;
  for (let i = 0; i < 18; i++) {
    const a0 = (i / 18) * Math.PI * 2;
    const a1 = a0 + Math.PI / 18;
    const R = h * 1.2;
    rays += `<path d="M${f(cx)},${f(cy)} L${f(cx + Math.cos(a0) * R)},${f(cy + Math.sin(a0) * R)} L${f(cx + Math.cos(a1) * R)},${f(cy + Math.sin(a1) * R)} Z"/>`;
  }

  // Four-point sparkles and confetti.
  const sparkle = (x, y, s, col, o) =>
    `<path d="M${f(x)},${f(y - s)} Q${f(x)},${f(y)} ${f(x + s)},${f(y)} Q${f(x)},${f(y)} ${f(x)},${f(y + s)} Q${f(x)},${f(y)} ${f(x - s)},${f(y)} Q${f(x)},${f(y)} ${f(x)},${f(y - s)} Z" fill="${col}" opacity="${o}"/>`;
  let sky = '';
  for (let i = 0; i < 26; i++) {
    const x = r() * w;
    const y = (0.15 + r() * 0.3) * h;
    sky += sparkle(x, y, (1.5 + r() * 3.5) * u, p.light ? ink : '#ffffff', f(p.light ? 0.25 + r() * 0.3 : 0.35 + r() * 0.6));
  }
  const confettiCols = [gold, '#ffffff', glow, p.light ? ink : '#ffd0d0'];
  let confetti = '';
  for (let i = 0; i < 22; i++) {
    const x = (0.08 + r() * 0.84) * w;
    const y = (0.14 + r() * 0.42) * h;
    const col = confettiCols[i % confettiCols.length];
    const rot = f(r() * 180);
    if (i % 3 === 0) {
      // a curled ribbon
      confetti += `<path d="M${f(x)},${f(y)} q${sw(5)},${sw(-6)} ${sw(10)},0 t${sw(10)},0" fill="none" stroke="${col}" stroke-width="${sw(2.4)}" stroke-linecap="round" transform="rotate(${rot} ${f(x)} ${f(y)})"/>`;
    } else if (i % 3 === 1) {
      confetti += `<rect x="${f(x)}" y="${f(y)}" width="${sw(4)}" height="${sw(8)}" rx="${sw(1)}" fill="${col}" transform="rotate(${rot} ${f(x)} ${f(y)})"/>`;
    } else {
      confetti += sparkle(x, y, 4.5 * u, col, 0.95);
    }
  }

  // The stands, with the crowd in club colours.
  const stand = (x0, x1, top, bottom) => {
    let crowd = '';
    const cols = ['#ffffff', glow, '#111111', gold, p.light ? '#c9b8b4' : '#ffd0d0'];
    for (let row = 0; row < 4; row++) {
      for (let x = x0 + 5 * u; x < x1 - 3 * u; x += 5.2 * u) {
        const y = top + (0.03 + row * 0.022) * h;
        crowd += `<circle cx="${f(x + (row % 2) * 2.4 * u)}" cy="${f(y)}" r="${sw(1.9)}" fill="${cols[Math.floor(r() * cols.length)]}" opacity="${f(0.55 + r() * 0.4)}"/>`;
      }
    }
    return `<path d="M${f(x0)},${f(bottom)} L${f(x0)},${f(top)} L${f(x1)},${f(top + 0.012 * h)} L${f(x1)},${f(bottom)} Z" fill="${p.stand}" stroke="${ink}" stroke-width="${sw(1.5)}"/>
      <path d="M${f(x0 - 4 * u)},${f(top - 0.006 * h)} L${f(x1 + 4 * u)},${f(top + 0.006 * h)}" stroke="${p.rim}" stroke-width="${sw(3)}" stroke-linecap="round"/>
      ${crowd}`;
  };

  // A lattice floodlight tower, its lamps and its beam.
  const tower = (x, headY, footY, beamTo) => {
    const hw = 0.085 * w;
    const hh = 0.055 * h;
    let lamps = '';
    for (let i = 0; i < 4; i++)
      for (let j = 0; j < 3; j++)
        lamps += `<circle cx="${f(x - hw + (hw * 2) * (i + 0.5) / 4)}" cy="${f(headY + hh * (j + 0.5) / 3)}" r="${sw(4.2)}" fill="${p.lamp}"/>`;
    let lattice = '';
    const legW = 0.03 * w;
    for (let y = headY + hh, k = 0; y < footY; y += 0.03 * h, k++) {
      const t0 = (y - headY) / (footY - headY);
      const t1 = (y + 0.03 * h - headY) / (footY - headY);
      const a = legW * (0.4 + t0 * 0.6);
      const b = legW * (0.4 + t1 * 0.6);
      lattice += k % 2 ? `M${f(x - a)},${f(y)} L${f(x + b)},${f(y + 0.03 * h)}` : `M${f(x + a)},${f(y)} L${f(x - b)},${f(y + 0.03 * h)}`;
    }
    const top = headY + hh;
    return `
      <polygon points="${f(x - hw * 0.8)},${f(top)} ${f(x + hw * 0.8)},${f(top)} ${f(beamTo + 0.24 * w)},${Y(0.84)} ${f(beamTo - 0.24 * w)},${Y(0.84)}" fill="${p.beam}" opacity="${f(p.beamOpacity * 0.55)}"/>
      <polygon points="${f(x - hw * 0.4)},${f(top)} ${f(x + hw * 0.4)},${f(top)} ${f(beamTo + 0.1 * w)},${Y(0.84)} ${f(beamTo - 0.1 * w)},${Y(0.84)}" fill="${p.beam}" opacity="${f(p.beamOpacity * 0.7)}"/>
      <g stroke="${p.towerBody}" stroke-width="${sw(2.6)}" stroke-linecap="round">
        <path d="M${f(x - legW * 0.4)},${f(top)} L${f(x - legW)},${f(footY)} M${f(x + legW * 0.4)},${f(top)} L${f(x + legW)},${f(footY)}"/>
        <path d="${lattice}" stroke-width="${sw(1.4)}"/>
      </g>
      <circle cx="${f(x)}" cy="${f(headY + hh / 2)}" r="${f(0.2 * w)}" fill="url(#lampGlow)"/>
      <rect x="${f(x - hw - 3 * u)}" y="${f(headY - 3 * u)}" width="${f(hw * 2 + 6 * u)}" height="${f(hh + 6 * u)}" rx="${sw(4)}" fill="${p.towerBody}" stroke="${ink}" stroke-width="${sw(1.5)}"/>
      ${lamps}`;
  };

  // The pitch in perspective, mown in stripes.
  const horizon = 0.6 * h;
  const foot = 0.9 * h;
  let pitch = `<rect x="0" y="${f(horizon)}" width="${w}" height="${f(foot - horizon)}" fill="${p.pitchA}"/>`;
  const vx = 0.5 * w;
  for (let i = -12; i < 12; i += 2) {
    const a = vx + (i / 12) * w * 0.9;
    const b = vx + ((i + 1) / 12) * w * 0.9;
    const A = vx + (i / 12) * w * 3;
    const B = vx + ((i + 1) / 12) * w * 3;
    pitch += `<path d="M${f(a)},${f(horizon)} L${f(b)},${f(horizon)} L${f(B)},${f(foot)} L${f(A)},${f(foot)} Z" fill="${p.pitchB}"/>`;
  }
  // Try line and 22, white chalk.
  pitch += `<path d="M0,${f(horizon + 0.012 * h)} H${w} M0,${f(horizon + 0.07 * h)} H${w}" stroke="#ffffff" stroke-opacity="0.75" stroke-width="${sw(1.6)}"/>`;

  // The posts, two-tone flat shading, with pads.
  // The posts stand left of centre; the ball sails over them to the right.
  const gx = 0.4 * w;
  const px = 0.12 * w;
  const pt = 0.2 * h;
  const pb = horizon + 0.02 * h;
  const cb = 0.43 * h;
  const pole = 0.02 * w;
  const postCol = p.light ? '#ffffff' : '#ffffff';
  const postShade = p.light ? mix('#ffffff', ctx.c.deep, 0.25) : '#d9d4d4';
  const upright = (x) => `
    <rect x="${f(x - pole / 2)}" y="${f(pt)}" width="${f(pole)}" height="${f(pb - pt)}" rx="${f(pole / 2)}" fill="${postCol}" stroke="${ink}" stroke-width="${sw(1.6)}"/>
    <rect x="${f(x)}" y="${f(pt + 2 * u)}" width="${f(pole / 2 - 1 * u)}" height="${f(pb - pt - 4 * u)}" fill="${postShade}"/>
    <rect x="${f(x - pole * 1.1)}" y="${f(pb - 0.075 * h)}" width="${f(pole * 2.2)}" height="${f(0.075 * h)}" rx="${sw(2)}" fill="${glow}" stroke="${ink}" stroke-width="${sw(1.6)}"/>
    <rect x="${f(x - pole * 1.1)}" y="${f(pb - 0.05 * h)}" width="${f(pole * 2.2)}" height="${f(0.012 * h)}" fill="#ffffff"/>`;
  const posts = `
    <rect x="${f(gx - px)}" y="${f(cb - pole / 2)}" width="${f(px * 2)}" height="${f(pole)}" rx="${f(pole / 2)}" fill="${postCol}" stroke="${ink}" stroke-width="${sw(1.6)}"/>
    ${upright(gx - px)}${upright(gx + px)}`;

  // The ball: in flight over the bar, spinning, with speed lines behind it.
  const bx = 0.68 * w;
  const by = 0.27 * h;
  const brx = 0.135 * w;
  const bry = 0.083 * w;
  const ang = -32;
  const speed = [0, 1, 2]
    .map((k) => {
      const off = (k - 1) * 0.045 * w;
      return `<path d="M${f(bx - brx * 0.9)},${f(by + off * 0.6)} l${f(-0.32 * w + k * 0.05 * w)},${f(0.2 * w - k * 0.02 * w)}" stroke="${p.light ? ink : '#ffffff'}" stroke-opacity="${f(0.55 - k * 0.12)}" stroke-width="${sw(5 - k)}" stroke-linecap="round" transform="rotate(${ang + 32} ${f(bx)} ${f(by)})"/>`;
    })
    .join('');
  const ball = `
    <g transform="rotate(${ang} ${f(bx)} ${f(by)})">
      <ellipse cx="${f(bx + 3 * u)}" cy="${f(by + 5 * u)}" rx="${f(brx)}" ry="${f(bry)}" fill="#000" opacity="0.25"/>
      <ellipse cx="${f(bx)}" cy="${f(by)}" rx="${f(brx)}" ry="${f(bry)}" fill="#ffffff" stroke="${ink}" stroke-width="${sw(2.2)}"/>
      <path d="M${f(bx - brx)},${f(by)} Q${f(bx)},${f(by + bry * 1.25)} ${f(bx + brx)},${f(by)} Q${f(bx)},${f(by + bry * 0.55)} ${f(bx - brx)},${f(by)} Z" fill="#e4dede"/>
      <path d="M${f(bx - brx * 0.62)},${f(by - bry * 0.78)} Q${f(bx - brx * 0.5)},${f(by)} ${f(bx - brx * 0.62)},${f(by + bry * 0.78)}" fill="none" stroke="${glow}" stroke-width="${sw(6)}"/>
      <path d="M${f(bx + brx * 0.62)},${f(by - bry * 0.78)} Q${f(bx + brx * 0.5)},${f(by)} ${f(bx + brx * 0.62)},${f(by + bry * 0.78)}" fill="none" stroke="${glow}" stroke-width="${sw(6)}"/>
      <path d="M${f(bx - brx)},${f(by)} Q${f(bx)},${f(by - bry * 0.35)} ${f(bx + brx)},${f(by)}" fill="none" stroke="${ink}" stroke-width="${sw(1.3)}" stroke-opacity="0.6"/>
      <path d="M${f(bx - brx * 0.25)},${f(by - bry * 0.62)} H${f(bx + brx * 0.25)}" stroke="${ink}" stroke-width="${sw(1.6)}" stroke-linecap="round"/>
      ${[-0.18, -0.06, 0.06, 0.18].map((t) => `<path d="M${f(bx + brx * t)},${f(by - bry * 0.74)} v${f(bry * 0.24)}" stroke="${ink}" stroke-width="${sw(1.4)}" stroke-linecap="round"/>`).join('')}
      <ellipse cx="${f(bx - brx * 0.25)}" cy="${f(by - bry * 0.45)}" rx="${f(brx * 0.35)}" ry="${f(bry * 0.16)}" fill="#ffffff" opacity="0.9"/>
    </g>
    <path d="M${f(bx - brx * 1.15)},${f(by - bry * 1.3)} a${f(brx * 1.3)},${f(bry * 1.6)} 0 0 1 ${f(brx * 0.9)},${f(-bry * 0.5)}" fill="none" stroke="${gold}" stroke-width="${sw(2.4)}" stroke-linecap="round"/>
    <path d="M${f(bx + brx * 1.1)},${f(by + bry * 1.1)} a${f(brx * 1.2)},${f(bry * 1.4)} 0 0 1 ${f(-brx * 0.8)},${f(bry * 0.55)}" fill="none" stroke="${gold}" stroke-width="${sw(2.4)}" stroke-linecap="round"/>`;

  return `
  <svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">
    <defs>
      ${commonDefs(ctx, p.glowColour)}
      <linearGradient id="sky" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="${p.bg}"/>
        <stop offset="0.22" stop-color="${p.skyMid}"/>
        <stop offset="0.6" stop-color="${p.horizon}"/>
      </linearGradient>
      <radialGradient id="lampGlow">
        <stop offset="0" stop-color="${p.light ? '#ffffff' : '#fff2d6'}" stop-opacity="${p.light ? 0.95 : 0.6}"/>
        <stop offset="1" stop-color="${p.light ? '#ffffff' : '#fff2d6'}" stop-opacity="0"/>
      </radialGradient>
      <radialGradient id="rayFade" cx="0.5" cy="0.6" r="0.6">
        <stop offset="0" stop-color="#fff" stop-opacity="1"/>
        <stop offset="1" stop-color="#fff" stop-opacity="0"/>
      </radialGradient>
      <mask id="rayMask"><rect width="${w}" height="${h}" fill="url(#rayFade)"/></mask>
      <linearGradient id="edges" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="${p.bg}" stop-opacity="1"/>
        <stop offset="0.07" stop-color="${p.bg}" stop-opacity="0.9"/>
        <stop offset="0.17" stop-color="${p.bg}" stop-opacity="0"/>
        <stop offset="0.7" stop-color="${p.bg}" stop-opacity="0"/>
        <stop offset="0.8" stop-color="${p.bg}" stop-opacity="0.92"/>
        <stop offset="0.84" stop-color="${p.bg}" stop-opacity="1"/>
        <stop offset="1" stop-color="${p.bg}" stop-opacity="1"/>
      </linearGradient>
      <linearGradient id="middleFade" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0.04" stop-color="#000"/><stop offset="0.17" stop-color="#fff"/>
        <stop offset="0.7" stop-color="#fff"/><stop offset="0.82" stop-color="#000"/>
      </linearGradient>
      <mask id="middle"><rect width="${w}" height="${h}" fill="url(#middleFade)"/></mask>
    </defs>
    <rect width="${w}" height="${h}" fill="${p.bg}"/>
    <rect width="${w}" height="${Y(0.62)}" fill="url(#sky)"/>
    <g fill="${p.light ? ink : '#ffffff'}" opacity="${p.light ? 0.05 : 0.06}" mask="url(#rayMask)">${rays}</g>
    ${sky}
    <path d="${ridge(w, h, 0.5 * h, 0.05 * h, 3, 1.8)}" fill="${p.far}" stroke="${p.rim}" stroke-opacity="0.35" stroke-width="${sw(1.2)}"/>
    ${stand(-6 * u, 0.33 * w, 0.48 * h, horizon + 2 * u)}
    ${stand(0.67 * w, w + 6 * u, 0.5 * h, horizon + 2 * u)}
    ${pitch}
    ${tower(0.11 * w, 0.165 * h, horizon + 0.01 * h, 0.42 * w)}
    ${tower(0.89 * w, 0.15 * h, horizon + 0.01 * h, 0.58 * w)}
    ${posts}
    ${speed}
    ${ball}
    ${confetti}
    <g mask="url(#middle)"><rect width="${w}" height="${h}" filter="url(#grain)" opacity="${p.light ? 0.5 : 1}"/></g>
    <rect width="${w}" height="${h}" fill="url(#edges)"/>
    ${ctx.nfc ? nfcBadge(0.85 * w, 0.665 * h, 0.085 * w, '#ffffff', ctx.c.background || '#8F0000') : ''}
  </svg>`;
}

// ---------------------------------------------------------------------------
// B. Hoops: the club's red, white and black hoops sweeping across, as on the
// shirt, with a fabric weave and a stitched seam.
function hoops(ctx) {
  const { w, h, c } = ctx;
  const s = h / 300;
  const band = h * 0.2;
  const colours = [c.background, '#ffffff', c.background, '#0b0b0b'];
  // Each hoop is the band between two curves: a shirt's hoops bow over the
  // chest and tilt with the body.
  const curve = (y0) => {
    const pts = [];
    for (let x = -w * 0.05; x <= w * 1.05; x += w / 80) {
      const u = x / w;
      pts.push([x, y0 - u * h * 0.55 - Math.sin(u * Math.PI) * h * 0.16]);
    }
    return pts;
  };
  let rows = '';
  for (let i = -3; i < 12; i++) {
    const top = curve(i * band);
    const bot = curve((i + 1) * band + 0.6);
    const d = 'M' + top.map((p) => `${f(p[0])},${f(p[1])}`).join(' L') + ' L' + bot.reverse().map((p) => `${f(p[0])},${f(p[1])}`).join(' L') + ' Z';
    rows += `<path d="${d}" fill="${colours[((i % 4) + 4) % 4]}"/>`;
  }
  // The hoops follow a shirt's curve: drawn straight, then bent by a gentle
  // wave displacement.
  return `
  <svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">
    <defs>
      ${commonDefs(ctx, '#ffffff')}
      ${readingShade(ctx, 0.15, 0.4)}
      <linearGradient id="fadeHoops" x1="0" x2="1" y1="0" y2="0">
        <stop offset="0.22" stop-color="#fff" stop-opacity="0"/>
        <stop offset="0.46" stop-color="#fff" stop-opacity="1"/>
      </linearGradient>
      <mask id="hoopMask"><rect width="${w}" height="${h}" fill="url(#fadeHoops)"/></mask>
      <filter id="bend" x="-10%" y="-10%" width="120%" height="120%">
        <feTurbulence type="turbulence" baseFrequency="${f(0.0016 / s)} ${f(0.0001)}" numOctaves="1" seed="4" result="t"/>
        <feDisplacementMap in="SourceGraphic" in2="t" scale="${f(60 * s)}" xChannelSelector="R" yChannelSelector="G"/>
      </filter>
      <pattern id="weave" width="${f(6 * s)}" height="${f(6 * s)}" patternUnits="userSpaceOnUse">
        <rect width="${f(6 * s)}" height="${f(6 * s)}" fill="none"/>
        <path d="M0,${f(3 * s)} H${f(6 * s)} M${f(3 * s)},0 V${f(6 * s)}" stroke="#000" stroke-opacity="0.035" stroke-width="${f(0.8 * s)}"/>
      </pattern>
      <linearGradient id="sheen" x1="0" x2="1" y1="0" y2="1">
        <stop offset="0" stop-color="#fff" stop-opacity="0.16"/>
        <stop offset="0.45" stop-color="#fff" stop-opacity="0"/>
        <stop offset="0.7" stop-color="#000" stop-opacity="0.18"/>
        <stop offset="1" stop-color="#000" stop-opacity="0.35"/>
      </linearGradient>
      <linearGradient id="base" x1="0" x2="1" y1="0" y2="1">
        <stop offset="0" stop-color="${c.deep}"/>
        <stop offset="1" stop-color="${c.background}"/>
      </linearGradient>
    </defs>
    <rect width="${w}" height="${h}" fill="url(#base)"/>
    <g mask="url(#hoopMask)">
      <g>${rows}</g>
      <rect width="${w}" height="${h}" fill="url(#weave)"/>
    </g>
    <path d="M${f(w * 0.36)},${f(h * 1.05)} C${f(w * 0.48)},${f(h * 0.4)} ${f(w * 0.62)},${f(h * 0.05)} ${f(w * 0.8)},${f(-h * 0.05)}" fill="none" stroke="#fff" stroke-opacity="0.75" stroke-width="${f(2 * s)}" stroke-dasharray="${f(9 * s)} ${f(7 * s)}"/>
    <rect width="${w}" height="${h}" fill="url(#sheen)"/>
    ${crest(ctx, w - ctx.crestRight, h * 0.5, h * ctx.crestScale, 0.35)}
    <rect width="${w}" height="${h}" fill="url(#shade)"/>
    <rect width="${w}" height="${h}" filter="url(#grain)"/>
  </svg>`;
}

// ---------------------------------------------------------------------------
// C. Heritage 1881: black, engraved banknote linework (guilloche) in the
// tier's metal, the founding year as a large engraved outline, the crest.
function heritage(ctx) {
  const { w, h, c } = ctx;
  const s = h / 300;
  const metal = ctx.tier ? ctx.tier.metal : '#d4d7dc';
  const ink = ctx.tier ? ctx.tier.ink : c.glow;
  // Two families of interfering sine waves: the moire is what makes it read
  // as engraving rather than as lines.
  const lines = (count, amp, freq, phaseStep, colour, opacity, yc, width) => {
    let out = '';
    for (let k = 0; k < count; k++) {
      const pts = [];
      for (let x = 0; x <= w; x += w / 300) {
        const u = x / w;
        const env = 0.55 + 0.45 * Math.sin(u * Math.PI);
        const y = yc + amp * env * Math.sin(u * freq * Math.PI * 2 + k * phaseStep) * Math.cos(u * 3.1 + k * 0.07);
        pts.push(`${f(x)},${f(y)}`);
      }
      out += `<polyline points="${pts.join(' ')}" fill="none" stroke="${colour}" stroke-opacity="${opacity}" stroke-width="${f(width * s)}"/>`;
    }
    return out;
  };
  const year = ctx.year || '';
  return `
  <svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">
    <defs>
      ${commonDefs(ctx, ink)}
      ${readingShade(ctx, 0.35, 0.45)}
      <radialGradient id="bg" cx="0.82" cy="0.5" r="0.9">
        <stop offset="0" stop-color="#241416"/>
        <stop offset="0.6" stop-color="#0d0a0b"/>
        <stop offset="1" stop-color="#060506"/>
      </radialGradient>
      <linearGradient id="metalLine" x1="0" x2="1">
        <stop offset="0" stop-color="${metal}" stop-opacity="0"/>
        <stop offset="0.2" stop-color="${metal}"/>
        <stop offset="0.8" stop-color="${metal}"/>
        <stop offset="1" stop-color="${metal}" stop-opacity="0"/>
      </linearGradient>
    </defs>
    <rect width="${w}" height="${h}" fill="url(#bg)"/>
    ${lines(26, h * 0.36, 2.2, 0.24, ink, 0.22, h * 0.5, 0.9)}
    ${lines(22, h * 0.3, 3.4, -0.29, metal, 0.12, h * 0.5, 0.7)}
    <text x="${f(w * 0.6)}" y="${f(h * 0.5)}" font-family="Oswald, 'Arial Narrow', sans-serif" font-weight="700" font-size="${f(h * 0.95)}" text-anchor="middle" dominant-baseline="central" fill="none" stroke="${metal}" stroke-opacity="0.16" stroke-width="${f(1.4 * s)}" letter-spacing="${f(h * 0.02)}">${year}</text>
    <rect x="0" y="${f(h - 7 * s)}" width="${w}" height="${f(1.6 * s)}" fill="url(#metalLine)" opacity="0.8"/>
    <rect x="0" y="${f(h - 3.5 * s)}" width="${w}" height="${f(1.2 * s)}" fill="${ink}" opacity="0.9"/>
    ${crest(ctx, w - ctx.crestRight, h * 0.5, h * ctx.crestScale, 0.7)}
    <rect width="${w}" height="${h}" fill="url(#shade)"/>
    <rect width="${w}" height="${h}" filter="url(#grain)"/>
  </svg>`;
}

// ---------------------------------------------------------------------------
// D. Valley Dawn: sunrise over the valley. Layered hills in the club's reds,
// the river winding along the valley floor, a row of terraced houses on the
// hillside.
function valley(ctx) {
  const { w, h, c } = ctx;
  const s = h / 300;
  const r = rng(21);
  // Terraced houses standing on the middle hill, each on the ground under it.
  const hill2 = ridgeY(w, h * 0.68, h * 0.14, 9, 2.6);
  let terraces = '';
  const unit = 12 * s;
  // Put the row on the flattest stretch of the hill left of the crest.
  let best = w * 0.2;
  let bestSlope = Infinity;
  for (let x0 = w * 0.08; x0 < w * 0.32; x0 += w / 100) {
    const slope = Math.abs(hill2(x0) - hill2(x0 + w * 0.22));
    if (slope < bestSlope) { bestSlope = slope; best = x0; }
  }
  for (let x = best, i = 0; x < best + w * 0.24; x += unit, i++) {
    const y = Math.min(hill2(x), hill2(x + unit)) + 1.5 * s;
    const hh = 8 * s;
    terraces += `<rect x="${f(x)}" y="${f(y - hh)}" width="${f(unit - 0.5 * s)}" height="${f(hh + 4 * s)}" fill="#3a060a"/>`;
    terraces += `<polygon points="${f(x - 0.5 * s)},${f(y - hh)} ${f(x + unit / 2)},${f(y - hh - 4.5 * s)} ${f(x + unit)},${f(y - hh)}" fill="#26040a"/>`;
    if (r() > 0.3) terraces += `<rect x="${f(x + unit * 0.3)}" y="${f(y - hh * 0.7)}" width="${f(unit * 0.24)}" height="${f(hh * 0.32)}" fill="#ffd77a" opacity="${f(0.6 + r() * 0.4)}"/>`;
    if (i % 2 === 0) terraces += `<rect x="${f(x + unit * 0.68)}" y="${f(y - hh - 6.5 * s)}" width="${f(2 * s)}" height="${f(4 * s)}" fill="#26040a"/>`;
  }
  const river = `M${f(w * 0.1)},${f(h + 4)} C${f(w * 0.3)},${f(h * 0.86)} ${f(w * 0.25)},${f(h * 0.8)} ${f(w * 0.45)},${f(h * 0.76)} S${f(w * 0.62)},${f(h * 0.7)} ${f(w * 0.7)},${f(h * 0.66)}`;
  return `
  <svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">
    <defs>
      ${commonDefs(ctx, '#ffd36b')}
      ${readingShade(ctx, 0.5, 0.5)}
      <linearGradient id="sky" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="${c.deep}"/>
        <stop offset="0.45" stop-color="${c.glow}"/>
        <stop offset="0.75" stop-color="#ff8a3d"/>
        <stop offset="1" stop-color="#ffd36b"/>
      </linearGradient>
      <radialGradient id="sun" cx="0.5" cy="0.64" r="0.32">
        <stop offset="0" stop-color="#fff4c7"/>
        <stop offset="0.12" stop-color="#ffe08a"/>
        <stop offset="0.4" stop-color="#ffb14d" stop-opacity="0.55"/>
        <stop offset="1" stop-color="#ff7a2f" stop-opacity="0"/>
      </radialGradient>
      <linearGradient id="riverGrad" x1="0" x2="1">
        <stop offset="0" stop-color="#ffd36b" stop-opacity="0.25"/>
        <stop offset="1" stop-color="#fff1c2" stop-opacity="0.9"/>
      </linearGradient>
    </defs>
    <rect width="${w}" height="${h}" fill="url(#sky)"/>
    <rect width="${w}" height="${h}" fill="url(#sun)"/>
    <path d="${ridge(w, h, h * 0.5, h * 0.12, 2, 1.6)}" fill="#d4402a" opacity="0.35"/>
    <path d="${ridge(w, h, h * 0.58, h * 0.16, 5, 2)}" fill="#b0141a" opacity="0.75"/>
    <path d="${ridge(w, h, h * 0.68, h * 0.14, 9, 2.6)}" fill="#7a080c"/>
    ${terraces}
    <path d="${ridge(w, h, h * 0.8, h * 0.12, 13, 3.2)}" fill="#4a0306"/>
    <path d="${river}" fill="none" stroke="url(#riverGrad)" stroke-width="${f(5 * s)}" stroke-linecap="round"/>
    <path d="${ridge(w, h, h * 0.95, h * 0.1, 17, 2.4)}" fill="#240104"/>
    ${crest(ctx, w - ctx.crestRight, h * 0.5, h * ctx.crestScale, 0.8)}
    <rect width="${w}" height="${h}" fill="url(#shade)"/>
    <rect width="${w}" height="${h}" filter="url(#grain)"/>
  </svg>`;
}

// P2. The same poster for Google Wallet's hero picture: Google's 5:4 hero
// (1032x812, "Google Wallet brand guidelines", Hero image) shows full width
// under the member's name. Cut from the middle of the portrait poster, where
// the posts, the ball and the floodlights are, with the top and bottom fading
// into the card's colour so picture and card run together.
function posterWide(ctx) {
  const { w, h } = ctx;
  const p = (FLOOD_STYLES[ctx.style] || FLOOD_STYLES.maroon).make(ctx.c);
  const H = Math.round(w * 1.25);
  const top = Math.round(0.105 * H);
  const inner = poster({ ...ctx, h: H, nfc: false });
  return `
  <svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">
    <defs>
      <linearGradient id="wideEdges" x1="0" x2="0" y1="0" y2="1">
        <stop offset="0" stop-color="${p.bg}" stop-opacity="1"/>
        <stop offset="0.1" stop-color="${p.bg}" stop-opacity="0"/>
        <stop offset="0.86" stop-color="${p.bg}" stop-opacity="0"/>
        <stop offset="1" stop-color="${p.bg}" stop-opacity="1"/>
      </linearGradient>
    </defs>
    <rect width="${w}" height="${h}" fill="${p.bg}"/>
    <g transform="translate(0,${-top})">${inner.replace(/^\s*<svg[^>]*>/, '<g>').replace(/<\/svg>\s*$/, '</g>')}</g>
    <rect width="${w}" height="${h}" fill="url(#wideEdges)"/>
  </svg>`;
}

// H. "Scan or tap at the bar": Google Wallet's image module, a full-width
// picture in the card's details (1860 wide, Google brand guidelines). Shows
// the three ways the card is used, with the contactless mark (owner,
// 2026-12-17: a clear banner in place of the badge on the match picture).
function howto(ctx) {
  const { w, h } = ctx;
  const p = (FLOOD_STYLES[ctx.style] || FLOOD_STYLES.maroon).make(ctx.c);
  const red = ctx.c.background || '#8F0000';
  const disc = p.light ? red : '#ffffff';
  const glyph = p.light ? '#ffffff' : red;
  const font = "'Segoe UI', 'Helvetica Neue', Arial, sans-serif";
  const r = h * 0.17;
  const cy = h * 0.53;
  // Two steps, no tap: the same Google card shows on phones without NFC and
  // in Google Wallet on iPhone, which cannot tap (owner, 2026-12-18: "No nfc
  // enabled device then never show that tap icon"). Google draws its own
  // contactless mark where a phone can tap.
  const xs = [w * 0.3, w * 0.7];
  // A QR in outline: three finder squares and a few modules.
  const qrIcon = (cx) => {
    const s = r * 1.05;
    const x0 = cx - s / 2;
    const y0 = cy - s / 2;
    const u = s / 7;
    const finder = (x, y) => `<rect x="${f(x)}" y="${f(y)}" width="${f(u * 2.6)}" height="${f(u * 2.6)}" rx="${f(u * 0.4)}" fill="none" stroke="${glyph}" stroke-width="${f(u * 0.55)}"/><rect x="${f(x + u * 0.85)}" y="${f(y + u * 0.85)}" width="${f(u * 0.9)}" height="${f(u * 0.9)}" fill="${glyph}"/>`;
    const dots = [[4.3, 4.3], [5.7, 4.3], [4.3, 5.7], [5.7, 5.7], [3.0, 3.0]]
      .map(([a, b]) => `<rect x="${f(x0 + a * u)}" y="${f(y0 + b * u)}" width="${f(u * 1.0)}" height="${f(u * 1.0)}" rx="${f(u * 0.2)}" fill="${glyph}"/>`)
      .join('');
    return finder(x0, y0) + finder(x0 + u * 4.4, y0) + finder(x0, y0 + u * 4.4) + dots;
  };
  const star = (cx) => {
    const R = r * 0.55;
    const pts = [];
    for (let i = 0; i < 10; i++) {
      const a = -Math.PI / 2 + (i * Math.PI) / 5;
      const rr = i % 2 ? R * 0.45 : R;
      pts.push(`${f(cx + rr * Math.cos(a))},${f(cy + rr * Math.sin(a))}`);
    }
    return `<polygon points="${pts.join(' ')}" fill="${glyph}" stroke="${glyph}" stroke-width="${f(R * 0.12)}" stroke-linejoin="round"/>`;
  };
  // The contactless mark alone (the same arcs as nfcBadge).
  const mark = (cx) => {
    const size = r * 0.74;
    const sw = size * 0.135;
    const half = (Math.PI / 180) * 50;
    const radii = [0.25, 0.5, 0.75, 1.0].map((k) => k * size);
    const ox = cx - (radii[0] * Math.cos(half) + radii[3]) / 2 - 0.02 * size;
    return radii.map((rr) => `<path d="M${f(ox + rr * Math.cos(-half))},${f(cy + rr * Math.sin(-half))} A${f(rr)},${f(rr)} 0 0 1 ${f(ox + rr * Math.cos(half))},${f(cy + rr * Math.sin(half))}" fill="none" stroke="${glyph}" stroke-width="${f(sw)}" stroke-linecap="round"/>`).join('');
  };
  const steps = [
    [qrIcon, 'Show the QR'],
    [star, 'Earn and spend points'],
  ];
  const label = p.light ? ctx.c.deep || '#3F0000' : '#ffffff';
  return `
  <svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">
    <rect width="${w}" height="${h}" fill="${p.bg}"/>
    <text x="${f(w / 2)}" y="${f(h * 0.2)}" text-anchor="middle" font-family="${font}" font-weight="800" font-size="${f(h * 0.13)}" fill="${label}">Your card at the bar</text>
    <path d="M${f(xs[0] + r * 1.3)},${f(cy)} H${f(xs[1] - r * 1.3)}" stroke="${label}" stroke-opacity="0.25" stroke-width="${f(h * 0.008)}" stroke-dasharray="${f(h * 0.02)} ${f(h * 0.02)}" stroke-linecap="round"/>
    ${steps.map(([icon, text], i) => `
      <circle cx="${f(xs[i])}" cy="${f(cy)}" r="${f(r)}" fill="${disc}"/>
      ${icon(xs[i])}
      <text x="${f(xs[i])}" y="${f(h * 0.88)}" text-anchor="middle" font-family="${font}" font-weight="600" font-size="${f(h * 0.075)}" fill="${label}">${text}</text>`).join('')}
  </svg>`;
}

const DESIGNS = {
  // Floodlights has colour styles; its pass colours come from the style.
  // Google's image module: how the card is used, with the contactless mark.
  howto: {
    name: 'Scan or tap',
    draw: howto,
    styles: FLOOD_STYLES,
    sizes: [['google', 'howto.png', 1860, 620]],
  },
  // Google's tall hero for the poster card (Generic pass).
  posterwide: {
    name: 'Matchday poster, Google',
    draw: posterWide,
    styles: FLOOD_STYLES,
    sizes: [['google', 'hero-poster.png', 1032, 812]],
  },
  floodlights: { name: 'Floodlights', draw: floodlights, styles: FLOOD_STYLES },
  // The full-card poster, in the same colour styles, at its own sizes (3:4).
  poster: {
    name: 'Matchday poster',
    draw: poster,
    // The contactless badge on the wallet cards (apple, google), not the app's.
    nfc: true,
    styles: FLOOD_STYLES,
    sizes: [
      // Apple poster pass artwork (iOS 27 posterGeneric): artwork.png,
      // 358x448 pt (Human Interface Guidelines, Wallet, Background), @2x @3x.
      ['apple', 'artwork.png', 358, 448],
      ['apple', 'artwork@2x.png', 716, 896],
      ['apple', 'artwork@3x.png', 1074, 1344],
      // The same shape for the app's card and the watches, so one layout
      // serves every screen.
      ['app', 'poster.png', 1074, 1344],
      ['watch', 'poster.png', 396, 496],
      ['wear', 'poster.png', 450, 563],
    ],
  },
  hoops: { name: 'Hoops', draw: hoops, pass: { bg: null, fg: '#ffffff', label: '#ffd9d9' } },
  heritage: { name: 'Heritage 1881', draw: heritage, pass: { bg: '#0d0a0b', fg: '#ffffff', label: null } },
  valley: { name: 'Valley Dawn', draw: valley, pass: { bg: null, fg: '#ffffff', label: '#ffe2a8' } },
};

/** Metals and inks for membership tiers (Heritage). venue.json can override. */
const DEFAULT_TIERS = {
  vice_president: { label: 'Vice President', metal: '#d9b35e', ink: '#b8892c' },
  senior: { label: 'Senior', metal: '#d4d7dc', ink: '#c41414' },
  social: { label: 'Social', metal: '#e9e4da', ink: '#8a8f99' },
  youth: { label: 'Youth', metal: '#ffffff', ink: '#e23a3a' },
};

module.exports = { DESIGNS, DEFAULT_TIERS, FLOOD_STYLES };
