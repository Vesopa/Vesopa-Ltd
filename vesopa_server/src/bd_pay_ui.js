'use strict';

/**
 * The Bangladesh pay pages (owner, 2026-12-12): menu.vesopa.com/m/CODE (the
 * printed sticker's page) and the success / failed / cancelled pages after it.
 *
 * Layout follows Teya's Hosted Checkout (one white card, small labels over
 * light fields, a full-width lime "Pay ৳…" button, "Powered by" at the foot)
 * and Stripe Checkout's order: express wallets first (Stripe's Express
 * Checkout Element draws Apple's and Google's own buttons, as both brands'
 * guidelines require, and opens the phone's own sheet: the money is taken
 * there and then), "or", then the other ways to pay. The Apple Pay and Google
 * Pay marks appear only as those official buttons or as acceptance marks;
 * never on a button of ours that does not open their sheet.
 *
 * Day and night follow the time on the customer's own device (owner: "day and
 * night following user device timezone automatically"); the system's
 * light/dark setting is the fallback with scripts off. Motion is skipped when
 * the device asks for reduced motion.
 */

const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const LOGO = (name) => `/m-assets/logos/${name}.png`;
const LOGO_NAMES = new Set(['visa', 'mastercard', 'amex', 'unionpay', 'applepay', 'googlepay', 'bkash', 'nagad', 'rocket', 'upay', 'dbbl', 'citybank', 'brac', 'islami']);

/** ৳1,25,000.00 in the Bangladeshi grouping (lakh, crore). */
function taka(minor) {
  const n = Number(minor || 0) / 100;
  const [i, f] = n.toFixed(2).split('.');
  const last3 = i.slice(-3);
  const rest = i.slice(0, -3).replace(/\B(?=(\d{2})+(?!\d))/g, ',');
  return `৳${rest ? rest + ',' + last3 : last3}.${f}`;
}

// The Vesopa V (three pieces), for "Powered by".
const V_MARK = '<svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true"><rect width="24" height="24" rx="6" fill="#0B0E0A"/><path d="M5.5 6.5h3.2l3.3 8.2 3.3-8.2h3.2L13.6 18h-3.2z" fill="#A5C715"/></svg>';
const LOCK = '<svg viewBox="0 0 24 24" width="14" height="14" aria-hidden="true"><path fill="currentColor" d="M12 2a5 5 0 0 0-5 5v3H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8a2 2 0 0 0-2-2h-1V7a5 5 0 0 0-5-5Zm-3 5a3 3 0 1 1 6 0v3H9Zm3 7a1.6 1.6 0 0 1 .9 2.9V19h-1.8v-2.1A1.6 1.6 0 0 1 12 14Z"/></svg>';

/** Day by the device's own clock, before first paint, and again every minute. */
const THEME_SCRIPT = `<script>(function(){function t(){var h=new Date().getHours();document.documentElement.setAttribute('data-theme',h>=6&&h<18?'day':'night')}t();setInterval(t,60000)})();</script>`;

const CSS = `
@font-face{font-family:'Taka';src:url(/m-assets/font/taka.ttf) format('truetype');unicode-range:U+09F3;font-display:swap}
:root{--bg:#f2efe6;--bg2:#eef3d9;--card:#fff;--ink:#0b0e0a;--muted:#5c615a;--soft:#8a8f87;--line:#e4e2d9;--field:#fff;--fieldline:#d9d7cd;
--lime:#a5c715;--limeInk:#0b0e0a;--limeHover:#b5d628;--focus:rgba(165,199,21,.45);--sel:#f6f9e6;--danger:#c0392b;--ok:#2e9d4f;
--shadow:0 1px 2px rgba(11,14,10,.06),0 12px 40px -12px rgba(11,14,10,.18);--r:16px;--fr:10px}
@media(prefers-color-scheme:dark){:root:not([data-theme=day]){--bg:#0b0e0a;--bg2:#141a0c;--card:#15181a;--ink:#f2efe6;--muted:#a9ada5;--soft:#7d8279;--line:#262a2c;--field:#101214;--fieldline:#2e3335;--sel:#1a2010;--shadow:0 1px 2px rgba(0,0,0,.4),0 18px 50px -14px rgba(0,0,0,.7)}}
:root[data-theme=night]{--bg:#0b0e0a;--bg2:#141a0c;--card:#15181a;--ink:#f2efe6;--muted:#a9ada5;--soft:#7d8279;--line:#262a2c;--field:#101214;--fieldline:#2e3335;--sel:#1a2010;--shadow:0 1px 2px rgba(0,0,0,.4),0 18px 50px -14px rgba(0,0,0,.7);color-scheme:dark}
:root[data-theme=day]{color-scheme:light}
*{box-sizing:border-box}html,body{margin:0}[hidden]{display:none!important}
body{min-height:100vh;background:radial-gradient(1200px 600px at 50% -10%,var(--bg2),transparent 70%),var(--bg);color:var(--ink);
font:16px/1.5 'Taka',-apple-system,BlinkMacSystemFont,"SF Pro Text","Segoe UI",Roboto,"Helvetica Neue",Arial,sans-serif;-webkit-font-smoothing:antialiased;transition:background-color .4s,color .4s}
main{max-width:480px;margin:0 auto;padding:max(20px,env(safe-area-inset-top)) 16px max(28px,env(safe-area-inset-bottom))}
.card{background:var(--card);border:1px solid var(--line);border-radius:var(--r);box-shadow:var(--shadow);padding:24px;position:relative;animation:rise .5s cubic-bezier(.2,.8,.2,1) both}
@keyframes rise{from{opacity:0;transform:translateY(14px) scale(.985)}to{opacity:1;transform:none}}
.head{display:flex;align-items:center;gap:12px;margin-bottom:18px}
.mono{flex:none;width:44px;height:44px;border-radius:12px;display:grid;place-items:center;background:var(--ink);color:var(--card);font-weight:800;font-size:18px;overflow:hidden}
.mono img{width:100%;height:100%;object-fit:contain;background:#fff}
.who{min-width:0}.who .name{font-weight:700;font-size:16px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.who .sec{display:flex;align-items:center;gap:5px;color:var(--muted);font-size:13px}
.cards3d{margin-left:auto;position:relative;width:86px;height:56px;perspective:600px;flex:none}
.c3{position:absolute;width:64px;height:42px;border-radius:7px;box-shadow:0 6px 16px -6px rgba(0,0,0,.45);display:flex;align-items:flex-end;justify-content:flex-end;padding:5px 6px;transform-style:preserve-3d}
.c3 img{height:12px;width:auto}
.c3.v{right:0;top:0;background:linear-gradient(135deg,#1a1f71,#3b46c4);animation:floatA 6s ease-in-out infinite}
.c3.m{left:0;bottom:0;background:linear-gradient(135deg,#1c1c1c,#444);animation:floatB 6s ease-in-out infinite}
.c3 .chip{position:absolute;left:6px;top:8px;width:11px;height:8px;border-radius:2px;background:linear-gradient(135deg,#e9d38a,#b99a3d)}
.c3.v img{filter:brightness(0) invert(1)}
@keyframes floatA{0%,100%{transform:rotateY(-14deg) rotateX(8deg) translateY(0)}50%{transform:rotateY(10deg) rotateX(-4deg) translateY(-3px)}}
@keyframes floatB{0%,100%{transform:rotateY(12deg) rotateX(6deg) translateY(0)}50%{transform:rotateY(-10deg) rotateX(-6deg) translateY(2px)}}
h1{font-size:15px;font-weight:600;color:var(--muted);margin:0 0 4px}
label.lab,.lab{display:block;font-size:13px;font-weight:600;color:var(--muted);margin:0 0 6px}
.amt{display:flex;align-items:center;gap:6px;background:var(--field);border:1px solid var(--fieldline);border-radius:var(--fr);padding:10px 14px;transition:border-color .15s,box-shadow .15s}
.amt:focus-within{border-color:var(--lime);box-shadow:0 0 0 4px var(--focus)}
.amt .cur{font-size:28px;font-weight:700;color:var(--muted)}
.amt input{flex:1;min-width:0;border:0;outline:0;background:transparent;color:var(--ink);font-family:inherit;font-weight:700;font-size:30px;line-height:1.2;font-variant-numeric:tabular-nums;padding:2px 0;letter-spacing:-.01em}
.fx{min-height:20px;margin:6px 2px 0;font-size:13px;color:var(--soft);font-variant-numeric:tabular-nums}
.err{color:var(--danger);font-size:14px;font-weight:600;margin:8px 2px 0}
.express{margin-top:18px}#ece{min-height:0}
.or{display:flex;align-items:center;gap:12px;color:var(--soft);font-size:13px;margin:18px 0 14px}.or:before,.or:after{content:"";flex:1;height:1px;background:var(--line)}
fieldset{border:0;margin:16px 0 0;padding:0}legend{padding:0}
.opt{position:relative;display:flex;align-items:center;gap:12px;background:var(--field);border:1px solid var(--fieldline);border-radius:var(--fr);padding:13px 14px;cursor:pointer;
transition:border-color .15s,background .15s,transform .12s,box-shadow .15s;-webkit-tap-highlight-color:transparent}
.opt+.opt{margin-top:8px}.opt:hover{border-color:var(--soft)}.opt:active{transform:scale(.99)}
.opt input{position:absolute;opacity:0;pointer-events:none}
.opt .dot{flex:none;width:18px;height:18px;border-radius:50%;border:2px solid var(--fieldline);display:grid;place-items:center;transition:border-color .15s}
.opt .dot:after{content:"";width:8px;height:8px;border-radius:50%;background:var(--lime);transform:scale(0);transition:transform .18s cubic-bezier(.3,1.6,.5,1)}
.opt:has(input:checked){border-color:var(--lime);background:var(--sel);box-shadow:0 0 0 1px var(--lime) inset}
.opt:has(input:checked) .dot{border-color:var(--lime)}.opt:has(input:checked) .dot:after{transform:scale(1)}
.opt:has(input:focus-visible){box-shadow:0 0 0 4px var(--focus)}
.opt.off{opacity:.5;cursor:not-allowed}
.opt .t{flex:1;min-width:0}.opt .t b{display:block;font-size:15px;font-weight:650}.opt .t small{display:block;color:var(--muted);font-size:13px;line-height:1.35}
.marks{flex:none;display:flex;align-items:center;gap:4px}
.mk{height:24px;min-width:36px;padding:3px 5px;border-radius:5px;background:#fff;border:1px solid #e6e6e6;display:grid;place-items:center}
.mk img{max-height:16px;max-width:44px;display:block}
.cycle{position:relative;width:46px;height:28px}
.cycle .mk{position:absolute;inset:0;opacity:0;transform:translateY(6px) scale(.9);animation:cyc 6s infinite}
.cycle .mk:nth-child(2){animation-delay:2s}.cycle .mk:nth-child(3){animation-delay:4s}
@keyframes cyc{0%{opacity:0;transform:translateY(6px) scale(.9)}6%,30%{opacity:1;transform:none}36%,100%{opacity:0;transform:translateY(-6px) scale(.9)}}
.opt .lg{display:flex;gap:5px;flex-wrap:wrap;margin-top:7px}
.pay{position:relative;overflow:hidden;display:flex;align-items:center;justify-content:center;gap:8px;width:100%;margin-top:18px;min-height:54px;border:0;border-radius:var(--fr);
background:var(--lime);color:var(--limeInk);font-family:inherit;font-weight:700;font-size:17px;line-height:1;cursor:pointer;transition:background .15s,transform .1s,box-shadow .15s;box-shadow:0 1px 0 rgba(255,255,255,.4) inset,0 6px 18px -8px rgba(120,150,0,.7)}
.pay:hover{background:var(--limeHover)}.pay:active{transform:scale(.985)}.pay:focus-visible{outline:0;box-shadow:0 0 0 4px var(--focus)}
.pay[disabled]{opacity:.55;cursor:not-allowed;box-shadow:none}
.pay.busy{pointer-events:none}.pay.busy:after{content:"";position:absolute;inset:0;background:linear-gradient(100deg,transparent 30%,rgba(255,255,255,.45) 50%,transparent 70%);animation:shine 1.1s linear infinite}
.spin{width:18px;height:18px;border-radius:50%;border:2.5px solid currentColor;border-right-color:transparent;animation:spin .8s linear infinite;display:none}.pay.busy .spin{display:block}
@keyframes spin{to{transform:rotate(360deg)}}@keyframes shine{from{transform:translateX(-100%)}to{transform:translateX(100%)}}
.trust{display:flex;align-items:center;gap:6px;justify-content:center;color:var(--soft);font-size:12.5px;margin-top:12px;text-align:center}
.foot{display:flex;align-items:center;justify-content:space-between;gap:10px;margin-top:18px;padding-top:14px;border-top:1px solid var(--line);font-size:12.5px;color:var(--soft)}
.foot a{color:inherit}.pow{display:flex;align-items:center;gap:6px}.pow b{color:var(--ink);font-weight:700}
.accepts{display:flex;justify-content:center;gap:5px;flex-wrap:wrap;margin-top:14px}
.accepts .mk{height:22px;min-width:32px}.accepts .mk img{max-height:14px;max-width:38px}
/* result pages */
.res{text-align:center}.res h2{font-size:22px;margin:10px 0 4px}.res .big{font-size:34px;font-weight:800;letter-spacing:-.02em;font-variant-numeric:tabular-nums;margin:2px 0 6px}
.res p{color:var(--muted);margin:6px 0}
.badge{width:72px;height:72px;margin:4px auto 0}
.badge circle{fill:none;stroke-width:3;stroke-dasharray:214;stroke-dashoffset:214;animation:draw .6s .1s cubic-bezier(.65,0,.35,1) forwards}
.badge path{fill:none;stroke-width:4;stroke-linecap:round;stroke-linejoin:round;stroke-dasharray:60;stroke-dashoffset:60;animation:draw .35s .6s cubic-bezier(.65,0,.35,1) forwards}
.badge.ok circle,.badge.ok path{stroke:var(--ok)}.badge.bad circle,.badge.bad path{stroke:var(--danger)}.badge.mid circle,.badge.mid path{stroke:var(--soft)}
.badge.ok{animation:pop .45s .85s cubic-bezier(.3,1.6,.5,1) both}
@keyframes draw{to{stroke-dashoffset:0}}@keyframes pop{0%{transform:scale(1)}50%{transform:scale(1.08)}100%{transform:scale(1)}}
.rows{text-align:left;margin:16px 0 4px;border:1px solid var(--line);border-radius:var(--fr);overflow:hidden}
.rows div{display:flex;justify-content:space-between;gap:12px;padding:10px 14px;font-size:14px}.rows div+div{border-top:1px solid var(--line)}
.rows span{color:var(--muted)}.rows b{font-weight:600;text-align:right;word-break:break-word}
.btn2{display:flex;align-items:center;justify-content:center;width:100%;min-height:50px;margin-top:10px;border-radius:var(--fr);border:1px solid var(--fieldline);background:transparent;color:var(--ink);font-family:inherit;font-weight:600;font-size:16px;line-height:1;text-decoration:none;cursor:pointer;transition:background .15s,transform .1s}
.btn2:hover{background:var(--sel)}.btn2:active{transform:scale(.985)}
a.pay{text-decoration:none}
.items{width:100%;border-collapse:collapse;margin:14px 0 4px;text-align:left;font-size:14px}
.items td{padding:7px 0;border-bottom:1px solid var(--line);vertical-align:top}.items td.n{width:2.2em;color:var(--muted)}
.items td.p{text-align:right;white-space:nowrap;font-variant-numeric:tabular-nums}.items .o{display:block;color:var(--muted);font-size:12.5px}
.items tr.t td{border-bottom:0;font-weight:700;padding-top:10px}.items tr.s td{border-bottom:0;color:var(--muted);padding:3px 0}
.receipt{text-align:left;font-size:12.5px;color:var(--soft);margin-top:12px;line-height:1.6}.receipt b{color:var(--ink)}
.actions{display:flex;flex-wrap:wrap;gap:8px;justify-content:center;margin-top:12px}.print{display:inline-flex;align-items:center;padding:9px 14px;border-radius:999px;border:1px solid var(--fieldline);color:var(--ink);background:transparent;font-family:inherit;font-weight:600;font-size:14px;line-height:1;text-decoration:none;cursor:pointer}
.test{display:inline-block;margin-top:10px;padding:3px 10px;border-radius:99px;background:#fff3cd;color:#7a5b00;font-size:12px;font-weight:700}
/* tablets and wide screens: Stripe Checkout's two panes, summary left */
@media(min-width:820px){main{max-width:920px;padding-top:56px}.split{display:grid;grid-template-columns:1fr 440px;gap:48px;align-items:start}
.side{padding-top:12px;animation:rise .5s both}.side .vn{font-size:15px;color:var(--muted);font-weight:600;margin-top:14px}.side .big{font-size:44px;font-weight:800;letter-spacing:-.02em;font-variant-numeric:tabular-nums;margin:6px 0}
.side .scene{margin-top:34px;height:180px;perspective:900px;position:relative}
.side .scene .c3{width:200px;height:126px;border-radius:14px;padding:12px 14px}.side .scene .c3 img{height:26px}.side .scene .c3 .chip{left:16px;top:22px;width:30px;height:22px;border-radius:5px}
.side .scene .c3.v{left:120px;top:0}.side .scene .c3.m{left:30px;top:44px}
.head .cards3d{display:none}}
@media(max-width:819px){.side{display:none}}
@media(max-width:360px){.card{padding:18px}.amt input{font-size:26px}}
/* option C: keypad, chips, EMI sheet */
.card.kp{max-width:420px;margin:0 auto}.kp .head{margin-bottom:6px}.kp .head .name{margin:0;font-size:16px;font-weight:700}.kp .sec{margin-left:auto;color:var(--muted);display:flex}
.kp .big{display:flex;align-items:baseline;justify-content:center;gap:4px;font-weight:800;font-size:52px;line-height:1.05;letter-spacing:-.02em;font-variant-numeric:tabular-nums;padding:10px 0 0;transition:color .15s}
.kp .big .cur{font-size:36px;font-weight:600;color:var(--muted)}.kp .big.empty #shown{color:var(--soft)}
.kp .fx{text-align:center;min-height:18px;margin:4px 0 0}.kp .err{text-align:center}
.chips{display:flex;flex-wrap:wrap;justify-content:center;gap:8px;padding:14px 0 4px}
.chip{flex:none;position:relative;display:flex;align-items:center;gap:6px;height:46px;padding:0 10px;border-radius:12px;border:1px solid var(--fieldline);background:var(--field);cursor:pointer;transition:transform .12s,border-color .18s,background .18s,opacity .18s}
.chip:active{transform:scale(.96)}.chip input{position:absolute;opacity:0;pointer-events:none}
.chip.on{border:2px solid var(--lime);background:var(--sel);padding:0 9px}.chip:has(input:focus-visible){box-shadow:0 0 0 4px var(--focus)}
.chip .mk{height:28px;min-width:0}.chip .mk img{max-height:18px;max-width:50px}
.chip .lock{display:none;color:var(--muted)}.chip.locked{opacity:.45}.chip.locked .lock{display:flex}
.emi{height:28px;padding:0 9px;border-radius:6px;background:var(--ink);color:var(--card);display:flex;align-items:center;font-weight:800;font-size:12px;letter-spacing:.06em}
.pad{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;margin-top:10px}
.key{height:56px;border:0;border-radius:14px;background:var(--field);border:1px solid var(--line);color:var(--ink);font-family:inherit;font-size:24px;font-weight:600;cursor:pointer;display:flex;align-items:center;justify-content:center;transition:background .12s,transform .08s;-webkit-tap-highlight-color:transparent}
.key:active{transform:scale(.94);background:var(--sel)}.key:focus-visible{outline:0;box-shadow:0 0 0 4px var(--focus)}
.kp .express{margin-top:12px}.kp .pay{margin-top:12px}
.scrim{position:fixed;inset:0;background:rgba(11,14,10,.45);animation:fd .2s ease;z-index:10}
.sheet{position:fixed;left:0;right:0;bottom:0;margin:0 auto;max-width:480px;background:var(--card);border-radius:20px 20px 0 0;padding:14px 22px max(26px,env(safe-area-inset-bottom));display:flex;flex-direction:column;align-items:center;gap:16px;z-index:11;animation:up .3s cubic-bezier(.2,.8,.2,1);box-shadow:0 -10px 40px -10px rgba(0,0,0,.35)}
.grab{width:40px;height:5px;border-radius:3px;background:var(--line)}
.sheet-top{display:flex;align-items:center;gap:12px}.big-emi{height:38px;padding:0 14px;font-size:16px;border-radius:9px}.sheet-min{font-size:30px;font-weight:800;font-variant-numeric:tabular-nums}
.bar{width:100%;height:10px;border-radius:6px;background:var(--line);overflow:hidden}.bar div{height:100%;width:0;background:var(--lime);border-radius:6px;transition:width .4s cubic-bezier(.2,.8,.2,1)}
.sheet-go{display:flex;gap:8px;width:100%}.sheet-go .btn2,.sheet-go .pay{flex:1;margin:0;min-height:52px}
@keyframes up{from{transform:translateY(100%)}to{transform:none}}@keyframes fd{from{opacity:0}to{opacity:1}}
/* the three ways to pay, the fading logos, EMI ring, Stripe on the page */
.acts{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;margin-top:12px}
.act{position:relative;height:96px;border-radius:16px;border:1px solid var(--fieldline);background:var(--field);color:var(--ink);cursor:pointer;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;padding:8px;font:inherit;transition:transform .12s,border-color .18s,box-shadow .18s,background .18s;-webkit-tap-highlight-color:transparent}
.act:hover{border-color:var(--lime)}.act:active{transform:scale(.96)}.act:focus-visible{outline:0;box-shadow:0 0 0 4px var(--focus)}
.act.busy{pointer-events:none;border-color:var(--lime);box-shadow:0 0 0 3px var(--focus)}.act.busy:after{content:"";position:absolute;inset:0;border-radius:16px;background:linear-gradient(100deg,transparent 30%,rgba(165,199,21,.25) 50%,transparent 70%);animation:shine 1.1s linear infinite}
.fader{position:relative;width:78px;height:34px}
.fader .mk{position:absolute;inset:0;height:34px;min-width:0;opacity:0;transform:scale(.92);transition:opacity .55s ease,transform .55s cubic-bezier(.2,.8,.2,1)}
.fader .mk.on{opacity:1;transform:none}.fader .mk img{max-height:22px;max-width:64px}
.act .wl{display:flex;gap:4px;align-items:center;opacity:.85}.act .wl img{height:12px;width:auto;filter:grayscale(1)}[data-theme=night] .act .wl img{filter:grayscale(1) invert(1)}
.dots{display:flex;gap:3px}.dots i{width:4px;height:4px;border-radius:50%;background:var(--fieldline);transition:background .3s,transform .3s}.dots i.on{background:var(--lime);transform:scale(1.4)}
.ringbox{position:relative;width:64px;height:64px;display:grid;place-items:center}
.ring{position:absolute;inset:0;transform:rotate(-90deg)}.ring circle{fill:none;stroke:var(--line);stroke-width:5}.ring .fill{stroke:var(--lime);stroke-linecap:round;transition:stroke-dasharray .5s cubic-bezier(.2,.8,.2,1)}
.emi-ico{display:grid;place-items:center;color:var(--ink)}.emi-act .emi-ico svg{width:34px;height:34px}
.emi-act .lock{position:absolute;right:-4px;bottom:-2px;width:22px;height:22px;border-radius:50%;background:var(--card);border:1px solid var(--line);display:grid;place-items:center;color:var(--muted);transition:opacity .25s,transform .25s}
.emi-tag{position:absolute;left:50%;bottom:-7px;transform:translateX(-50%);height:16px;padding:0 6px;border-radius:5px;background:var(--ink);color:var(--card);font-size:10px;font-weight:800;letter-spacing:.08em;display:grid;place-items:center}.big-tag{height:22px;font-size:13px;padding:0 9px;bottom:-4px}.emi-act.open .emi-tag{background:var(--lime);color:#0B0E0A}
.emi-act.locked .emi-ico{opacity:.45}.emi-act.open .lock{opacity:0;transform:scale(.5)}
.emi-act.open{border-color:var(--lime);box-shadow:0 8px 22px -14px rgba(120,150,0,.9)}.emi-act.open .ringbox{animation:pop .45s cubic-bezier(.3,1.6,.5,1)}
@keyframes pop{0%{transform:scale(1)}50%{transform:scale(1.12)}100%{transform:scale(1)}}
.shake{animation:shk .35s}@keyframes shk{20%,60%{transform:translateX(-6px)}40%,80%{transform:translateX(6px)}}
.cardview{animation:rise .35s cubic-bezier(.2,.8,.2,1) both}
.cv-head{display:flex;align-items:center;gap:10px;margin:6px 0 14px}.cv-head .sec{margin-left:auto;color:var(--muted);display:flex}
.back{width:44px;height:44px;border-radius:12px;border:1px solid var(--fieldline);background:var(--field);color:var(--ink);display:grid;place-items:center;cursor:pointer}
.cv-amt{font-weight:800;font-size:26px;font-variant-numeric:tabular-nums}
#ece{margin-bottom:4px}.cardview .or{margin:14px 0}.cardview .or span{display:none}
.pe{min-height:56px;border:1px solid var(--fieldline);border-radius:12px;background:var(--field);padding:17px 14px;transition:border-color .15s,box-shadow .15s}.pe.StripeElement--focus{border-color:var(--lime);box-shadow:0 0 0 4px var(--focus)}.pe.StripeElement--invalid{border-color:var(--danger)}.pe-wait{display:grid;place-items:center;height:22px;color:var(--lime)}.pe-wait .spin{display:block;width:20px;height:20px}
.sheet-ring{position:relative;width:120px;height:120px;display:grid;place-items:center}.big-ring circle{stroke-width:4}.sheet-ring .emi-ico svg{width:52px;height:52px}
.steps{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:6px;width:100%}.steps i{height:10px;border-radius:5px;background:var(--line);transition:background .35s}.steps i.on{background:var(--lime)}
.sheet-nums{display:flex;align-items:baseline;gap:6px;font-weight:800;font-size:24px;font-variant-numeric:tabular-nums}.sheet-nums .slash{color:var(--soft);font-weight:600}.sheet-nums span:last-child{color:var(--muted);font-size:18px}
@media(prefers-reduced-motion:reduce){*,*:before,*:after{animation:none!important;transition:none!important}.cycle .mk:first-child{opacity:1;transform:none}.badge circle,.badge path{stroke-dashoffset:0}}
@media print{body{background:#fff}.card{box-shadow:none;border:0}.pay,.btn2,.actions,.foot{display:none}}
`;

function shell({ title, body, head = '', refresh }) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="robots" content="noindex"><meta name="format-detection" content="telephone=no">
<meta name="theme-color" content="#0b0e0a" media="(prefers-color-scheme: dark)"><meta name="theme-color" content="#f2efe6" media="(prefers-color-scheme: light)">
${refresh ? `<meta http-equiv="refresh" content="${Number(refresh)}">` : ''}
<title>${esc(title)}</title>${THEME_SCRIPT}<style>${CSS}</style>${head}</head><body><main>${body}</main></body></html>`;
}

function mono(venue, logo) {
  return `<div class="mono">${logo ? `<img src="${esc(logo)}" alt="">` : esc(String(venue || 'V').trim().charAt(0).toUpperCase())}</div>`;
}

function cardScene(cls = '') {
  return `<div class="${cls}" aria-hidden="true"><div class="c3 m"><span class="chip"></span><img src="${LOGO('mastercard')}" alt=""></div><div class="c3 v"><span class="chip"></span><img src="${LOGO('visa')}" alt=""></div></div>`;
}

function foot() {
  return `<div class="foot" style="justify-content:center"><span class="pow" title="Powered by Vesopa">${V_MARK}<b>Vesopa</b></span></div>`;
}

const mk = (n, alt) => `<span class="mk"><img src="${LOGO(n)}" alt="${esc(alt)}" decoding="async"></span>`;

/**
 * The pay page (option C, owner 2026-12-12), symbols only. Under the keypad,
 * three big buttons start a payment:
 *   Card   Stripe on this page (owner: "Card pressed to enter details and pay
 *          hiding the rest"): everything else hides; Apple Pay and Google Pay
 *          (Express Checkout, where this host is set up for them) and the
 *          card form (Payment Element), then Pay. No script: Stripe Checkout.
 *   Mobile bKash, Nagad, Rocket, upay and the banks, one button whose logo
 *          fades from one to the next (BosheBoshe / SSLCommerz).
 *   EMI    a ring fills as the amount nears ৳5,000; locked until then, and
 *          tapped while locked it opens a sheet with the steps to go.
 * Words only for screen readers and errors.
 */
const EMI_ICON = '<svg viewBox="0 0 48 48" width="40" height="40" aria-hidden="true"><rect x="6" y="11" width="36" height="26" rx="5" fill="none" stroke="currentColor" stroke-width="3"/><path d="M6 18h36" stroke="currentColor" stroke-width="3"/><rect x="11" y="25" width="7" height="6" rx="1.5" fill="#A5C715"/><rect x="20.5" y="25" width="7" height="6" rx="1.5" fill="currentColor" opacity=".55"/><rect x="30" y="25" width="7" height="6" rx="1.5" fill="currentColor" opacity=".25"/></svg>';
const BACK = '<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg>';

function payPage({ venue, logo, code, amount = '', error = '', cards, wallet, stripePk, emiMin, minMinor, maxMinor, cardMin, rates }) {
  const action = `/m/${encodeURIComponent(code)}`;
  const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '.', '0', 'del']
    .map((k) => `<button type="button" class="key" data-k="${k}" aria-label="${k === 'del' ? 'Delete' : k}">${k === 'del' ? '<svg viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 5H9l-6 7 6 7h12z"/><path d="M17 9l-6 6M11 9l6 6"/></svg>' : k}</button>`).join('');
  const fade = (names) => `<span class="fader">${names.map(([n, alt], i) => `<span class="mk${i ? '' : ' on'}"><img src="${LOGO(n)}" alt="${esc(alt)}"></span>`).join('')}</span>`;
  const mobile = [['bkash', 'bKash'], ['nagad', 'Nagad'], ['rocket', 'Rocket'], ['upay', 'upay'], ['dbbl', 'Dutch-Bangla Bank'], ['citybank', 'City Bank'], ['brac', 'BRAC Bank'], ['islami', 'Islami Bank']];
  const ring = '<svg class="ring" viewBox="0 0 64 64" aria-hidden="true"><circle cx="32" cy="32" r="28"/><circle class="fill" id="emiRing" cx="32" cy="32" r="28" pathLength="100" stroke-dasharray="0 100"/></svg>';
  const body = `<div class="card kp">
    <div class="head">${mono(venue, logo)}<div class="who"><h1 class="name">${esc(venue)}</h1></div><span class="sec" title="Secure payment" aria-label="Secure payment">${LOCK}</span></div>
    <form method="post" action="${esc(action)}" id="f" novalidate>
      <input type="hidden" name="amount" id="amount" value="${esc(amount)}">
      <div id="main">
        <div class="big" aria-live="polite" aria-label="Amount in taka"><span class="cur">৳</span><span id="shown">0</span></div>
        <div class="fx" id="fx"></div>
        ${error ? `<p class="err" role="alert">${esc(error)}</p>` : '<p class="err" id="err" role="alert" hidden></p>'}
        <div class="pad" id="pad">${keys}</div>
        <div class="acts" id="methods" aria-label="Payment method">
          ${cards ? `<button type="submit" name="via" value="card" class="act" id="actCard" aria-label="Card, Apple Pay, Google Pay">
            ${fade([['visa', 'Visa'], ['mastercard', 'Mastercard'], ['amex', 'American Express']])}
            <span class="wl"><img src="${LOGO('applepay')}" alt="Apple Pay"><img src="${LOGO('googlepay')}" alt="Google Pay"></span></button>` : ''}
          <button type="submit" name="via" value="mobile" class="act" id="actMobile" aria-label="bKash, Nagad, Rocket, upay or bank">${fade(mobile)}<span class="dots" aria-hidden="true">${mobile.map(() => '<i></i>').join('')}</span></button>
          <button type="submit" name="via" value="emi" class="act emi-act locked" id="actEmi" aria-label="Card EMI, from ${esc(taka(emiMin))}">
            <span class="ringbox">${ring}<span class="emi-ico">${EMI_ICON}</span><span class="lock">${LOCK}</span><span class="emi-tag">EMI</span></span></button>
        </div>
      </div>
      ${cards ? `<div id="cardView" class="cardview" hidden>
        <div class="cv-head"><button type="button" class="back" id="back" aria-label="Back">${BACK}</button><span class="cv-amt" id="cvAmt"></span></div>
        ${wallet ? '<div id="ece"></div><div class="or" id="cvOr" hidden><span></span></div>' : ''}
        <div id="pe" class="pe" aria-label="Card"><div class="pe-wait"><span class="spin"></span></div></div>
        <p class="err" id="cvErr" role="alert" hidden></p>
        <button class="pay" id="cardPay" type="button"><span class="spin"></span><span id="cardPayTxt">Pay</span></button>
      </div>` : ''}
    </form>
    ${foot()}
  </div>
  <div class="scrim" id="scrim" hidden></div>
  <div class="sheet" id="sheet" role="dialog" aria-modal="true" aria-label="EMI from ${esc(taka(emiMin))}" hidden>
    <span class="grab"></span>
    <div class="sheet-ring"><svg class="ring big-ring" viewBox="0 0 64 64" aria-hidden="true"><circle cx="32" cy="32" r="28"/><circle class="fill" id="sheetRing" cx="32" cy="32" r="28" pathLength="100" stroke-dasharray="0 100"/></svg><span class="emi-ico">${EMI_ICON}</span><span class="emi-tag big-tag">EMI</span></div>
    <div class="steps" id="steps">${[1, 2, 3, 4, 5].map(() => '<i></i>').join('')}</div>
    <div class="sheet-nums"><span id="sheetHave"></span><span class="slash">/</span><span>${taka(emiMin).replace(/\.00$/, '')}</span></div>
    <div class="sheet-go"><button type="button" class="btn2" id="sheetOk">OK</button><button type="button" class="pay" id="sheetMin">${taka(emiMin).replace(/\.00$/, '')}</button></div>
  </div>`;
  const cfg = { code, minMinor, maxMinor, cardMin, emiMin, rates: rates || null, pk: stripePk || null, wallet: Boolean(wallet), amount: String(amount || '') };
  const script = `<script>window.BDPAY=${JSON.stringify(cfg).replace(/</g, '\\u003c')};</script>
<script>${PAGE_JS}</script>${stripePk ? '<script src="https://js.stripe.com/v3/" async></script>' : ''}`;
  return shell({ title: `Pay ${venue}`, body: body + script });
}

const PAGE_JS = `(function(){
var C=window.BDPAY,$=function(i){return document.getElementById(i)},f=$('f'),hid=$('amount'),shown=$('shown'),fx=$('fx'),er=$('err'),main=$('main'),cv=$('cardView'),
 sheet=$('sheet'),scrim=$('scrim'),emiAct=$('actEmi'),emiRing=$('emiRing'),sheetRing=$('sheetRing');
var s=(C.amount||'').replace(/[^0-9.]/g,'');
function minor(){if(!/^\\d{1,7}(\\.\\d{1,2})?$/.test(s))return NaN;return Math.round(Number(s)*100)}
function tk(m){var n=(m/100).toFixed(2).split('.'),i=n[0],l=i.slice(-3),r=i.slice(0,-3).replace(/\\B(?=(\\d{2})+(?!\\d))/g,',');return '৳'+(r?r+','+l:l)+'.'+n[1]}
function grp(t){var p=t.split('.'),i=p[0]||'0',l=i.slice(-3),r=i.slice(0,-3).replace(/\\B(?=(\\d{2})+(?!\\d))/g,',');return (r?r+','+l:l)+(p.length>1?'.'+p[1]:'')}
function money(v,c){try{return new Intl.NumberFormat(undefined,{style:'currency',currency:c}).format(v)}catch(e){return c+' '+v.toFixed(2)}}
function say(el,t){if(!el)return;el.hidden=!t;el.textContent=t||''}
function shake(el){if(!el)return;el.classList.remove('shake');void el.offsetWidth;el.classList.add('shake')}
function upd(){var m=minor(),ok=isFinite(m)&&m>0;hid.value=s;shown.textContent=s?grp(s):'0';shown.parentNode.classList.toggle('empty',!s);
 fx.textContent=(ok&&C.rates)?'≈ '+['USD','GBP','EUR'].filter(function(c){return C.rates[c]}).map(function(c){return money(m/100*C.rates[c],c)}).join(' · '):'';
 var p=Math.min(100,Math.round((ok?m:0)/C.emiMin*100)),open=p>=100;
 emiRing.setAttribute('stroke-dasharray',p+' 100');sheetRing.setAttribute('stroke-dasharray',p+' 100');
 emiAct.classList.toggle('locked',!open);emiAct.classList.toggle('open',open);
 var st=$('steps').children;for(var i=0;i<st.length;i++)st[i].className=(ok?m:0)>=(i+1)*C.emiMin/5?'on':'';
 $('sheetHave').textContent=tk(ok?m:0).replace(/\\.00$/,'');say(er,'')}
function key(k){if(k==='del')s=s.slice(0,-1);else if(k==='.'){if(s.indexOf('.')<0)s=(s||'0')+'.'}else if(s.length<10&&!/\\.\\d\\d$/.test(s))s=(s==='0'?k:s+k);upd()}
$('pad').addEventListener('click',function(e){var b=e.target.closest('.key');if(!b)return;key(b.dataset.k);if(navigator.vibrate&&navigator.userActivation&&navigator.userActivation.isActive)navigator.vibrate(8)});
document.addEventListener('keydown',function(e){if(!sheet.hidden){if(e.key==='Escape')closeSheet();return}if(cv&&!cv.hidden){if(e.key==='Escape')closeCard();return}if(e.metaKey||e.ctrlKey||e.altKey)return;if(/^[0-9.]$/.test(e.key)){key(e.key);e.preventDefault()}else if(e.key==='Backspace'){key('del');e.preventDefault()}});
function need(min,btn){var m=minor();if(isFinite(m)&&m>=min&&m<=C.maxMinor)return true;say(er,m>C.maxMinor?'≤ '+tk(C.maxMinor):'≥ '+tk(min));shake(btn);shake(shown.parentNode);return false}
function openSheet(){scrim.hidden=false;sheet.hidden=false;$('sheetOk').focus()}
function closeSheet(){scrim.hidden=true;sheet.hidden=true}
scrim.addEventListener('click',closeSheet);$('sheetOk').addEventListener('click',closeSheet);
$('sheetMin').addEventListener('click',function(){s=String(C.emiMin/100);upd();closeSheet()});
f.addEventListener('click',function(e){var b=e.target.closest('.act');if(!b)return;
 if(b===emiAct&&emiAct.classList.contains('locked')){e.preventDefault();openSheet();return}
 var min=b.value==='card'?C.cardMin:b.value==='emi'?C.emiMin:C.minMinor;if(!need(min,b)){e.preventDefault();return}
 if(b.value==='card'&&C.pk&&window.Stripe){e.preventDefault();openCard();return}
 b.classList.add('busy')});
window.addEventListener('pageshow',function(e){if(e.persisted){document.querySelectorAll('.act').forEach(function(b){b.classList.remove('busy')});upd()}});
// ---- Stripe on the page: Apple Pay, Google Pay, card --------------------------
var st,elsW,card,ece,payBtn=$('cardPay'),cvErr=$('cvErr');
function dark(){return document.documentElement.getAttribute('data-theme')==='night'}
function intent(m){return fetch('/m/'+encodeURIComponent(C.code)+'/intent',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:(m/100).toFixed(2)})})
 .then(function(r){return r.json().then(function(j){if(!r.ok)throw new Error(j.error||'The payment did not start.');return j})})}
function openCard(){var m=minor();main.hidden=true;cv.hidden=false;$('cvAmt').textContent=tk(m);$('cardPayTxt').textContent='Pay '+tk(m);say(cvErr,'');
 if(!st){st=Stripe(C.pk);var d=dark();
  card=st.elements({appearance:{theme:d?'night':'stripe'}}).create('card',{hidePostalCode:true,disableLink:true,iconStyle:'solid',style:{base:{fontSize:'17px',fontFamily:'Inter, system-ui, sans-serif',color:d?'#F2EFE6':'#0B0E0A','::placeholder':{color:d?'#7d8279':'#8a8f87'},iconColor:d?'#A5C715':'#4A600B'},invalid:{color:'#c0392b',iconColor:'#c0392b'}}});
  $('pe').innerHTML='';card.mount('#pe');card.on('change',function(e){say(cvErr,e.error?e.error.message:'')});card.on('ready',function(){card.focus()});
  if(C.wallet){elsW=st.elements({mode:'payment',amount:m,currency:'bdt',paymentMethodTypes:['card']});
   ece=elsW.create('expressCheckout',{buttonHeight:52,buttonType:{applePay:'plain',googlePay:'plain'},buttonTheme:{applePay:d?'white':'black',googlePay:d?'white':'black'},paymentMethods:{link:'never',amazonPay:'never',paypal:'never'},layout:{maxColumns:2,maxRows:1}});
   ece.on('ready',function(ev){var a=ev.availablePaymentMethods;$('cvOr').hidden=!(a&&(a.applePay||a.googlePay))});
   ece.on('click',function(ev){ev.resolve({business:{name:document.querySelector('.who .name').textContent}})});
   ece.on('confirm',function(){var mm=minor();elsW.submit().then(function(r){if(r&&r.error)throw r.error;return intent(mm)})
    .then(function(j){return st.confirmPayment({elements:elsW,clientSecret:j.client_secret,confirmParams:{return_url:j.return_url},redirect:'if_required'}).then(function(res){if(res.error)throw res.error;location.href=j.return_url})})
    .catch(function(e){say(cvErr,(e&&e.message)||'The payment did not go through.')})});
   ece.mount('#ece')}}
 else if(elsW)elsW.update({amount:m});setTimeout(function(){window.scrollTo({top:0,behavior:'smooth'})},0)}
function closeCard(){cv.hidden=true;main.hidden=false}
if($('back'))$('back').addEventListener('click',closeCard);
// The card: an intent in taka, then Stripe's own confirmation (it shows 3-D Secure itself).
function pay(){var m=minor();payBtn.classList.add('busy');say(cvErr,'');
 intent(m).then(function(j){return st.confirmCardPayment(j.client_secret,{payment_method:{card:card}}).then(function(res){if(res.error)throw res.error;location.href=j.return_url})})
 .catch(function(e){payBtn.classList.remove('busy');say(cvErr,(e&&e.message)||'The payment did not go through.')})}
if(payBtn)payBtn.addEventListener('click',pay);
// The logos take turns, fading (owner: "mobile wallets button changes with fade animations").
if(!matchMedia('(prefers-reduced-motion: reduce)').matches)document.querySelectorAll('.fader').forEach(function(fd,j){var k=fd.children,i=0,dots=fd.parentNode.querySelector('.dots');
 function show(){for(var x=0;x<k.length;x++)k[x].classList.toggle('on',x===i);if(dots)for(var y=0;y<dots.children.length;y++)dots.children[y].className=y===i?'on':''}
 show();setTimeout(function(){setInterval(function(){i=(i+1)%k.length;show()},1700)},j*450)});
upd();
})();`;

/** Success, failed, cancelled and "confirming" pages for a Bangladesh payment. */
function resultPage({ kind, venue, logo, amountMinor, method, when, ref, retryUrl, payUrl, receiptHtml = '', itemsHtml = '', test = '', refresh }) {
  const icons = {
    ok: '<svg class="badge ok" viewBox="0 0 72 72" aria-hidden="true"><circle cx="36" cy="36" r="34"/><path d="M22 37l9 9 19-20"/></svg>',
    bad: '<svg class="badge bad" viewBox="0 0 72 72" aria-hidden="true"><circle cx="36" cy="36" r="34"/><path d="M26 26l20 20M46 26L26 46"/></svg>',
    mid: '<svg class="badge mid" viewBox="0 0 72 72" aria-hidden="true"><circle cx="36" cy="36" r="34"/><path d="M26 36h20"/></svg>',
  };
  const T = {
    paid: { icon: icons.ok, title: 'Payment successful', line: 'Thank you. You can close this page, or show it to staff if they ask.' },
    failed: { icon: icons.bad, title: 'Payment failed', line: 'No money was taken. If your bank or wallet shows a hold, it is released automatically.' },
    cancelled: { icon: icons.mid, title: 'Payment cancelled', line: 'You cancelled before paying, so nothing was charged.' },
    checking: { icon: '<div class="badge" style="display:grid;place-items:center"><span class="spin" style="display:block;width:44px;height:44px;border-width:4px;color:var(--lime)"></span></div>', title: 'Confirming your payment…', line: 'This takes a few seconds. Please keep this page open.' },
    waiting: { icon: '', title: `Pay ${esc(venue)}`, line: 'Pay by bKash, Nagad, Rocket, upay or card.' },
  }[kind];
  const rows = [
    ['Paid to', esc(venue)],
    method ? ['Method', esc(method)] : null,
    when ? ['Date', esc(when)] : null,
    ref ? ['Reference', esc(ref)] : null,
  ].filter(Boolean).map(([k, v]) => `<div><span>${k}</span><b>${v}</b></div>`).join('');
  const buttons = kind === 'paid' ? receiptHtml
    : kind === 'checking' ? ''
      : `${payUrl ? `<a class="pay" href="${esc(payUrl)}">Pay ${taka(amountMinor)}</a>` : ''}${retryUrl ? `<a class="${payUrl ? 'btn2' : 'pay'}" href="${esc(retryUrl)}">${kind === 'failed' ? 'Try again' : 'Pay now'}</a>` : ''}
         ${retryUrl && kind !== 'waiting' ? `<a class="btn2" href="${esc(retryUrl)}#methods">Choose another way to pay</a>` : ''}`;
  const body = `<div class="card res">
    <div class="head" style="justify-content:center;margin-bottom:6px">${mono(venue, logo)}<div class="who" style="text-align:left"><div class="name">${esc(venue)}</div><div class="sec">${LOCK} Secure payment</div></div></div>
    ${T.icon}<h2>${T.title}</h2><div class="big">${taka(amountMinor)}</div><p>${T.line}</p>
    ${rows ? `<div class="rows">${rows}</div>` : ''}${itemsHtml}
    ${buttons}${kind === 'waiting' ? `<div class="accepts">${mk('bkash', 'bKash')}${mk('nagad', 'Nagad')}${mk('rocket', 'Rocket')}${mk('upay', 'upay')}${mk('visa', 'Visa')}${mk('mastercard', 'Mastercard')}</div>` : ''}${test}
    ${foot()}
  </div>`;
  return shell({ title: `${T.title} · ${venue}`, body, refresh });
}

module.exports = { payPage, resultPage, taka, LOGO_NAMES };
