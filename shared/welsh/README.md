# Welsh for the websites

One engine for vesopaepos.com, vesopasoftware.com (with the client portal),
auth.vesopa.com, go.vesopa.com and passport.vesopa.com. The pages stay written in English; the
finished page is read sentence by sentence and each sentence is swapped for its
Welsh (`welsh.js`). What a page's own scripts write later is swapped in the
browser (`welsh-client.js`). A sentence with no Welsh shows in English, so a new
page never breaks.

| Site | Wiring | The Welsh | How it gets there |
| --- | --- | --- | --- |
| vesopaepos.com | `vesopa_web/src/welsh-site.js` | `vesopa_web/src/welsh/cy.json`, `cy-live.json` | as each page is served |
| vesopasoftware.com | `vesopasoftware/server/lib/welsh-site.js` | `vesopasoftware/server/welsh/…` | as each page is served |
| auth.vesopa.com | `vesopa_auth/src/welsh-site.js` | `vesopa_auth/src/welsh/…` | as each page is served; tokens, keys and JSON are never touched |
| go. and passport.vesopa.com | `vesopa_go/tool/build_welsh_site.js` | `vesopa_go/web/cy/…` | files, made by the tool before upload |

- Addresses: `/cy/` in front of the English one, with `hreflang` both ways and
  both in each `sitemap.xml`. Accounts, orders and the client portal keep one
  address and follow the visitor's choice (cookie `vesopa_lang`).
- `cy.json` is for words in the pages, `cy-live.json` for words that scripts,
  notices and form answers use. The key is the English exactly: `<1>…</1>` is a
  link or bold words, `{1}` a value the page fills in. Both may move.
- Vesopa's sign-in follows the site that sent the person: a Welsh page adds
  `ui_locales=cy` when it sends somebody to auth.vesopa.com. Any application may.
- Changing the engine: edit it here, run `python tool/sync_welsh.py`.
- New English on a page: `node shared/welsh/extract.js <site folder> --pages …
  --scripts …` lists every sentence. Running a site with `WELSH_MISSES=<file>`
  writes down each one that still has no Welsh.
- Test: `node --test shared/welsh/test/*.test.js`.
- Blog posts on vesopaepos.com: `cy-blog.json` and `blog-posts.json` (vesopa_web/blog-kit/README.md).
- Still in English: staff pages (`/admin`, `/portal/admin`), older blog posts, emails,
  PDFs, go.vesopa.com/install and /bd.
