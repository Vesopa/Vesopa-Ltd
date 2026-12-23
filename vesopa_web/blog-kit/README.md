# Blog kit for vesopaepos.com

How the posts of September to December 2026 were made. The posts themselves are
rows in `blog_posts`, and their pictures are in `public/uploads` on the server.

1. `build_images.py <folder of screenshots>` draws the covers and picture panels.
2. `build_posts.py` holds the words, links and dates, and writes `posts.json`.
3. `node check.js` runs each post through the site's own HTML filter.
4. `publish.py [slug ...]` backs up the table, adds what is new, and rewrites only
   the posts you name. It never replaces a picture and needs no restart.

Welsh: put each English line and its Welsh in `src/welsh/cy-blog.json`, add the
post's address to `src/welsh/blog-posts.json`, and deploy the site. A post that is
not in that list stays in English. Watch for lines with "for" or "and" in them: an
older pattern can translate half of one, so every line needs its own entry.
`WELSH_MISSES=<file>` (shared/welsh/README.md) lists what is still in English.
Screens come from a local copy of the back office with made-up figures.
