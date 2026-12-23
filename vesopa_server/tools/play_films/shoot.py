"""The screens in the home page's films, frame by frame: the Echo's own pages
(alexa/vesopa-play/store/stage.html draws them) and the TV page Vesopa Go casts
(vesopa_go/web/site/app/cast/google). Nothing about a screen is written here,
only what happens when. Used by make.py."""
import json
import pathlib
import re
import subprocess

HERE = pathlib.Path(__file__).resolve().parent
SERVER = HERE.parents[1]
STORE = SERVER / 'alexa' / 'vesopa-play' / 'store'
TV = SERVER.parent / 'vesopa_go' / 'web' / 'site' / 'app' / 'cast' / 'google' / 'index.html'
FPS = 24

LIME, AMBER, VENUE = '#C6E24A', '#F5B301', 'The Vesopa Kitchen'


def _card(no, where, items, when, colour=LIME):
    return {'id': no, 'badge': f'#{no}', 'where': where, 'items': items, 'when': when, 'colour': colour}


def _kitchen(cards):
    return ['kitchen', {'title': f'Orders · {len(cards)} live', 'venue': VENUE, 'look': {'accent': LIME}, 'cards': cards}]


def _collect(ready, making):
    return ['customer', {'title': 'Ready for collection', 'venue': VENUE, 'look': {'accent': LIME}, 'ready': ready, 'making': making}]


def _bill(lines, total, paid=False):
    return ['customer', {'title': 'Thank you' if paid else 'Your order', 'venue': VENUE, 'look': {'accent': LIME}, 'bill': {
        'label': 'Paid' if paid else 'Total', 'total': total, 'paid': paid, 'lines': [{'name': n, 'price': p, 'more': False} for n, p in lines]}}]


_five = [_card('12', 'Table 4', '2 Cawl, Bread roll, Side salad', '9 min', AMBER), _card('13', 'Takeaway', 'Toastie, Tomato soup, Flat white', '6 min'),
         _card('14', 'Table 9', '2 Leek pie, Chips, Mushy peas', '4 min'), _card('15', 'Bar', 'Burger, Fries', '3 min'), _card('16', 'Table 2', '4 Welsh cakes, Pot of tea', '1 min')]
_new = ('17', 'Table 7', 'Fish and chips', 'now')
_lines = [('2 x Latte', '£6.80'), ('Bacon roll', '£5.50'), ('Bara brith', '£3.20')]

# name: (seconds, [(at, what)]). The last of each leads into its first, so it loops.
TVS = {
    'kitchen': (12, [(0, _kitchen([*_five, _card(*_new)])), (2.6, _kitchen([_five[0], _card(*_new, AMBER), *_five[1:]])), (5.6, _kitchen(_five)), (8.4, _kitchen([*_five, _card(*_new)]))]),
    'customer': (12, [(0, _collect(['38', '40', '41'], ['42', '43', '44', '45'])), (1.6, _collect(['38', '40', '41', '42'], ['43', '44', '45'])),
                      (4.6, _bill(_lines[:1], '£6.80')), (5.8, _bill(_lines[:2], '£12.30')), (7, _bill(_lines, '£15.50')), (8.8, _bill(_lines, '£15.50', True)), (11, _collect(['38', '40', '41'], ['42', '43', '44', '45']))]),
}
ECHOS = {
    'bill': (12, [(0, 'bill4'), (1.8, 'paid'), (3.8, 'numbers'), (4.8, 'numbers42'), (7.4, 'bill2'), (8.7, 'bill3'), (10, 'bill4')]),
    'orders': (10, [(0, 'three'), (1.6, 'four'), (4.2, 'rushed'), (6.6, 'three')]),
    'song': (10, [(0, 'songA'), (5, 'songB')]),
}

ECHO_JS = """
SCREENS_IN => { for (const [k, v] of Object.entries(SCREENS_IN)) SCREENS[k] = v; stage.style.height = '800px';
  const B = 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400"><rect width="400" height="400" fill="#F2EFE6"/><circle cx="200" cy="200" r="132" fill="#5E7A0E"/><circle cx="200" cy="200" r="84" fill="#A5C715"/><circle cx="200" cy="200" r="22" fill="#0B0E0A"/></svg>');
  let was = '';
  window.moment = (name, since, t) => {
    if (name !== was) { stage.replaceChildren(page(name)); was = name; if (name === 'songB') $$('img', stage).forEach((x) => { if (x.src === COVER) x.src = B; }); }
    const el = stage.firstChild;
    if (name === 'four') arriveAt($$('[data-touch=card]', el)[3], since, 0);
    if (name === 'numbers42') { const n = $$('[data-type=Container]', el).filter((x) => x.style.width === '50%')[2], k = p(since, 0, 0.52); n.style.opacity = k; n.style.transformOrigin = '20% 50%'; n.style.transform = `scale(${mix(0.6, 1, k)})`; }
    if (/^song/.test(name)) { $('[data-id=song] [data-type=Frame] [data-type=Frame]', el).style.width = `${(name === 'songA' ? 24 : 0) + (since + 1) / 2}%`; bars(el, t); }
  }; }
"""


def _frames(page, seconds, events, draw, moving):
    """One picture for every frame; the same object again where nothing moved."""
    out, last, key = [], None, None
    for f in range(round(seconds * FPS)):
        t = f / FPS
        i = max(n for n, (at, _) in enumerate(events) if at <= t + 1e-6)
        since = t - events[i][0]
        now = (i, f if moving(i, since) else None)
        if now != key:
            draw(page, i, since, t)
            last, key = page.screenshot(type='png'), now
        out.append(last)
    return out


def shoot(play, name):
    """The film `name`'s screen, one PNG (bytes) a frame."""
    browser = play.chromium.launch()
    if name in TVS:
        seconds, events = TVS[name]
        page = browser.new_page(viewport={'width': 1280, 'height': 720})
        html = re.sub(r'<script src="https://www\.gstatic[^>]*></script>', '', TV.read_text('utf-8')).replace('window.vesopaShow = show;', 'window.draw = render;').replace('tick(); setInterval(tick, 1000);', '')
        html = html.replace('"Inter", "Roboto"', '"InterV"').replace('<style>', '<style>@font-face{font-family:InterV;src:url(/inter.woff2);font-weight:100 900}', 1)
        page.route('**/*', lambda r: r.fulfill(path=SERVER / 'public/assets/v2/inter-latin.woff2') if r.request.url.endswith('.woff2') else r.fulfill(body=html, content_type='text/html'))
        page.goto('http://films.test/')
        put = "([r, s]) => { window.draw(r, s, []); document.getElementById('clock').textContent = '12:40'; }"
        page.evaluate("document.fonts.load('800 20px InterV')")
        for _, e in events:  # once round first, so the first frame follows the last
            page.evaluate(put, e)
        page.evaluate('document.getAnimations().forEach(a => a.finish())')
        arrives = 3 if name == 'kitchen' else 1

        def draw(pg, i, since, _):
            pg.evaluate(put, events[i][1])
            pg.evaluate('ms => document.getAnimations().forEach(a => { a.pause(); a.currentTime = ms; })', since * 1000 if i == arrives else 9999)
        frames = _frames(page, seconds, events, draw, lambda i, s: s < 0.6 and i == arrives)
    else:
        seconds, events = ECHOS[name]
        page = browser.new_page(viewport={'width': 1280, 'height': 800})
        stage = STORE.joinpath('stage.html').read_text('utf-8')
        gen = subprocess.run(['node', str(STORE / 'screens.js')], check=True, capture_output=True).stdout.decode('utf-8')
        mine = json.loads(subprocess.run(['node', str(HERE / 'screens.js')], check=True, capture_output=True).stdout)

        def serve(r):
            u = r.request.url
            if u.endswith('.woff2'):
                r.fulfill(path=SERVER / 'public/assets/v2/archivo-latin.woff2')
            elif u.endswith('screens.gen.js'):
                r.fulfill(body=gen, content_type='text/javascript; charset=utf-8')
            else:
                r.fulfill(body=stage, content_type='text/html; charset=utf-8')
        page.route('**/*', serve)
        page.goto('http://films.test/')
        page.evaluate('ready')
        page.evaluate(ECHO_JS, mine)
        frames = _frames(page, seconds, events, lambda pg, i, since, t: pg.evaluate('a => moment(...a)', [events[i][1], since, t]),
                         lambda i, s: name == 'song' or (s < 0.6 and events[i][1] in ('four', 'numbers42')))
    browser.close()
    return seconds, frames
