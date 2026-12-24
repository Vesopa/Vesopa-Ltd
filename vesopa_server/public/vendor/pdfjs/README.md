# pdf.js 4.4.168 (Mozilla, Apache-2.0)

From the npm package `pdfjs-dist@4.4.168`, legacy build, unchanged:

- `pdf.min.mjs`
- `pdf.worker.min.mjs`
- `standard_fonts/LiberationSans-*.ttf`, under the SIL Open Font License (`standard_fonts/LICENSE_LIBERATION`)

The back office's receipt viewer (`public/app.js`, `showReceipt`) uses it to draw the receipt PDF inside the page. Chrome on Android has no PDF viewer of its own, so this is what makes the receipt show inline there (owner, 2026-12-10).

The server's receipt PDF uses the standard Helvetica font without embedding it. pdf.js draws Helvetica with Liberation Sans, which has the same metrics, so the receipt looks the same on every device.
