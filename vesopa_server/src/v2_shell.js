/**
 * The new back office's page (/v2/, 2026-12-09): the classic index.html with
 * `data-shell="v2"` on <html> (app.js then puts /v2 in front of every
 * address) and v2.css and v2.js added. Same pages, same scripts: nothing can
 * go missing. Used by server.js and by test/backoffice-v2-browser.test.js.
 */
function toV2(html) {
  return String(html)
    .replace('<html', '<html data-shell="v2"')
    // Its own app manifest, so "Install app" installs /v2/ (2026-12-10).
    .replace('href="/manifest.webmanifest"', 'href="/manifest-v2.webmanifest"')
    .replace('</head>', '    <link rel="stylesheet" href="/v2.css" />\n</head>')
    .replace('<script src="/app.js"></script>', '<script src="/v2.js"></script>\n    <script src="/app.js"></script>');
}

module.exports = { toV2 };
