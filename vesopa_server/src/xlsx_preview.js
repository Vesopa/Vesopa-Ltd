/**
 * A workbook as plain data, so a template can be looked at in the browser
 * before it is downloaded (owner, 2026-12-11: "View button opens implicitly
 * and download button downloads the editable sample").
 */
const ExcelJS = require('exceljs');

const text = (v) => {
  if (v === null || v === undefined) return '';
  if (v instanceof Date) return v.toISOString().slice(0, 10);
  if (typeof v === 'object') {
    if (Array.isArray(v.richText)) return v.richText.map((r) => r.text).join('');
    if ('result' in v) return text(v.result);
    if ('text' in v) return String(v.text);
    if ('hyperlink' in v) return String(v.hyperlink);
  }
  return String(v);
};

async function sheetsOf(buffer, { maxRows = 40, maxCols = 20 } = {}) {
  const wb = new ExcelJS.Workbook();
  await wb.xlsx.load(Buffer.from(buffer));
  return wb.worksheets.map((ws) => {
    const rows = [];
    ws.eachRow({ includeEmpty: false }, (row) => {
      if (rows.length >= maxRows) return;
      const cells = [];
      for (let c = 1; c <= Math.min(ws.columnCount, maxCols); c += 1) cells.push(text(row.getCell(c).value));
      if (cells.some((x) => x !== '')) rows.push(cells);
    });
    return { name: ws.name, rows };
  }).filter((s) => s.rows.length);
}

module.exports = { sheetsOf };
