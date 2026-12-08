"""Screenshots of vesopaepos.com's buying flow, for payment-provider reviews
(Google Pay & Wallet Console, Stripe, Apple Pay): item selection, checkout,
the payment page, desktop and phone.

    python -I tool/website_payment_screenshots.py OUTDIR [PAY_URL] [SETUP_URL]

PAY_URL / SETUP_URL: a /pay/pi_... and a /pay/seti_... link (the payment and
save-card pages need a real order or sign-up behind them; locally, use links
made with Stripe test keys). Google Pay and Apple Pay buttons only draw on a
device that has them set up, so a headless browser shows the rest of the page.
"""
import os
import sys

from playwright.sync_api import sync_playwright

SITE = 'https://vesopaepos.com'
out = sys.argv[1]
pay_url = sys.argv[2] if len(sys.argv) > 2 else None
setup_url = sys.argv[3] if len(sys.argv) > 3 else None
os.makedirs(out, exist_ok=True)

SHOTS = [
    ('01-item-selection-hardware', f'{SITE}/hardware', None),
    ('02-item-selection-product', f'{SITE}/hardware/vesopa-till-15-wing', None),
    ('03-pre-purchase-basket-checkout', f'{SITE}/hardware/checkout?cart=WING:1,CP-80303:1', None),
    ('04-item-selection-plans', f'{SITE}/pricing', None),
    ('05-pre-purchase-trial', f'{SITE}/trial?period=12', 'trial'),
]
if pay_url:
    SHOTS.append(('06-payment-method-screen', pay_url, 'pay'))
if setup_url:
    SHOTS.append(('07-payment-method-save-card-trial', setup_url, 'pay'))

with sync_playwright() as p:
    b = p.chromium.launch()
    for device, vp in (('desktop', {'width': 1366, 'height': 900}), ('phone', {'width': 390, 'height': 844})):
        ctx = b.new_context(viewport=vp, device_scale_factor=2 if device == 'phone' else 1, locale='en-GB')
        # No cookie banner on the screenshots: the site's own "essential only" choice.
        ctx.add_init_script("try{localStorage.setItem('vesopa_cc', JSON.stringify({essential:true,analytics:false,marketing:false,t:Date.now()}))}catch(e){}")
        page = ctx.new_page()
        for name, url, kind in SHOTS:
            # Stripe keeps connections open, so its pages never go network-idle.
            page.goto(url, wait_until='load' if kind == 'pay' else 'networkidle', timeout=60000)
            if kind == 'trial':
                # Walk the three steps to the last one, without submitting.
                for _ in range(2):
                    nxt = page.locator('[data-tr-next]')
                    if nxt.is_visible():
                        nxt.click()
                        page.wait_for_timeout(500)
                page.fill('input[name=venue]', 'The Example Arms')
                page.fill('input[name=email]', 'owner@example.com')
            if kind == 'pay':
                # Stripe's elements load in their own frames: wait until the form has height.
                try:
                    page.wait_for_function("() => { const f = document.querySelector('#element iframe'); return f && f.getBoundingClientRect().height > 150; }", timeout=30000)
                except Exception:
                    pass
                page.wait_for_timeout(3000)
            # The site's own pop-ups (install-the-app bar, cookie note) off the pictures.
            page.add_style_tag(content='.vck, .vck-toast { display: none !important; }')
            page.evaluate("() => { const b = document.getElementById('addToHomeScreen'); if (b) { let p = b; for (let i = 0; i < 4 && p.parentElement && p.parentElement !== document.body; i++) p = p.parentElement; p.style.display = 'none'; } }")
            page.evaluate("""() => { for (const el of document.querySelectorAll('body *')) {
                const t = (el.textContent || '').trim();
                const s = getComputedStyle(el);
                if ((s.position === 'fixed' || s.position === 'sticky') && /Add to Home Screen|Cookies accepted/.test(t) && t.length < 300) el.style.display = 'none';
            } }""")
            page.wait_for_timeout(800)
            path = os.path.join(out, f'{name}-{device}.png')
            if kind == 'pay':
                # Stripe's frames only paint inside the window: a tall window instead of a full-page capture.
                page.set_viewport_size({'width': vp['width'], 'height': 1700 if device == 'phone' else 1100})
                page.wait_for_timeout(2500)
                page.screenshot(path=path)
                page.set_viewport_size(vp)
            else:
                page.screenshot(path=path, full_page=True)
            print(path)
        ctx.close()
    b.close()
