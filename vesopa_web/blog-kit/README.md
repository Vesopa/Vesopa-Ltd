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

## The comparison posts (24 December 2026)

`compare-posts.json` holds two posts: Tap to Pay (Vesopa Go, Teya, Dojo, Stripe and their
card machines) and EPOS (Vesopa, Square, SumUp, Epos Now, Lightspeed).

- Pictures: `python3 build_compare_images.py`, into `img/`, from files in this repository.
  The card machines are our own drawings; the logos are the official files, unaltered.
- Words: `build_compare_posts.py`. Every figure about another company was read on its own
  UK page on the date given and is linked in the post. To change one, read the page again,
  move the date, and run the script.
- To publish: Actions > Back office - patch, target `website`, files
  `src/blog-feed.js` (an empty box means the back office's own default file), run `blog-publish`, confirm `deploy`. It keeps a copy of the posts table on the server, adds
  what is not there yet, and leaves the rest alone.
- `blog-true-dates` (same place) was run on 24 December 2026, once, with the fix of the same day:
  it put each post's "last changed" date back, which every visit used to move. Not again: it
  would undo the dates of posts edited since.

## Pictures on the site

Upload a cover once, at 1600 × 900. The site makes the small copies itself
(`src/blog-images.js`), shows a blur first, and loads the right size as it is scrolled to.

To change a picture that is already up, commit the server's copy to `public/uploads` first, then
the new one over it, and send it with Actions > Back office - patch, target `website`. The
workflow replaces a file only when git knows the version before it.
