/**
 * Terminals in the reports (Nicky, Pontardawe RFC, 2026-11-24): "If there are
 * 2 terminals It should be just Terminal 1 & Terminal 2, and an option rename
 * them. Ability to name Vesopa Go Terminals ... or an option to hide from
 * reporting."
 *
 *   node test/report-terminals.test.js
 */
const assert = require('assert');
const { terminalsInUse, runReport } = require('../src/reports');
const { tillLabels } = require('../src/till_sites');
const { namesFrom, goDeviceNames } = require('../src/go_device_names');

function pool({ names = [] } = {}) {
  return {
    async query(sql) {
      if (/ALTER TABLE bo_till_names/.test(sql)) {
        const e = new Error('dup'); e.code = 'ER_DUP_FIELDNAME'; throw e;
      }
      if (/FROM epos_orders o\s+WHERE o.email = \?\s+GROUP BY o.terminal/.test(sql)) {
        return [[
          { terminal: 'DESKTOP-33SR5PJ', sales: 2901 },
          { terminal: 'DESKTOP-K97NU7G', sales: 2419 },
          { terminal: 'Nickys-PC', sales: 2 },
          { terminal: 'OLD-BAR-PC', sales: 37 },
          { terminal: 'Android (Vesopa Go) B2AF', sales: 3 },
          { terminal: null, sales: 4 },
        ]];
      }
      if (/FROM bo_terminals/.test(sql)) {
        return [[
          { kind: 'till', terminal_no: 1, name: null, device_name: 'DESKTOP-33SR5PJ', revoked_at: null },
          { kind: 'till', terminal_no: 2, name: null, device_name: 'DESKTOP-K97NU7G', revoked_at: null },
          // Terminal 1's old PC, replaced: its sales are Terminal 1's too.
          { kind: 'till', terminal_no: 1, name: null, device_name: 'OLD-BAR-PC', revoked_at: new Date() },
          { kind: 'go', terminal_no: 3, name: null, device_name: 'Android (Vesopa Go) B2AF', revoked_at: null },
        ]];
      }
      if (/FROM bo_till_names/.test(sql)) return [names];
      return [[]];
    },
  };
}

(async () => {
  const list = await terminalsInUse({ pool: pool(), office: 'v@example.com' });
  const labels = list.map((t) => t.label);
  assert.deepStrictEqual(labels, ['Nickys-PC', 'Terminal 1', 'Terminal 2', 'Vesopa Go 3', 'Unknown terminal']);
  const t1 = list.find((t) => t.label === 'Terminal 1');
  assert.strictEqual(t1.sales, 2901 + 37, 'both PCs that were Terminal 1');
  assert.strictEqual(t1.value, 'named:Terminal 1');
  assert.strictEqual(list.find((t) => t.label === 'Terminal 2').value, 'DESKTOP-K97NU7G');
  console.log('  ok  terminals are Terminal 1, Terminal 2 and Vesopa Go 3, not computer names');

  const renamed = await terminalsInUse({
    pool: pool({ names: [
      { terminal: 'DESKTOP-33SR5PJ', label: 'Bar', hidden: 0 },
      { terminal: 'Android (Vesopa Go) B2AF', label: null, hidden: 1 },
    ] }),
    office: 'v@example.com',
  });
  const r = renamed.map((t) => t.label);
  assert.ok(r.includes('Bar'), 'a name given in Sites wins');
  assert.ok(!r.includes('Vesopa Go 3'), 'a hidden one is not offered');
  console.log('  ok  renamed in Sites, and a Vesopa Go handset hidden from reports');

  // An iPad set up when Go called every Apple device an iPhone: its sales stay
  // under that name, and people read iPad (owner, 2026-12-25).
  const ipad = 'iPhone (Vesopa Go) 0B63';
  const reported = [
    { device_id: 'go-0b63aa', name: ipad, platform: 'ios', form: 'tablet' },
    { device_id: 'go-51b0aa', name: 'iPhone (Vesopa Go) 51B0', platform: 'ios', form: 'phone' },
    { device_id: 'go-b2afaa', name: 'Android (Vesopa Go) B2AF', platform: 'android', form: 'tablet' },
    { device_id: 'go-77ddaa', name: 'iPad (Vesopa Go) 77DD', platform: 'ios', form: 'tablet' },
  ];
  const names = namesFrom(reported);
  assert.strictEqual(names.of(ipad), 'iPad (Vesopa Go) 0B63');
  assert.strictEqual(names.of(`${ipad} reader`), 'iPad (Vesopa Go) 0B63 reader');
  for (const same of ['iPhone (Vesopa Go) 51B0', 'Android (Vesopa Go) B2AF', 'iPad (Vesopa Go) 77DD', `${ipad}9`, 'Bar', '', null]) {
    assert.strictEqual(names.of(same), same);
  }
  assert.strictEqual(names.stored('0b63aa'), ipad, 'Terminals has the id without go-');
  assert.strictEqual(names.stored('nobody'), null);
  const none = await goDeviceNames({ query: async () => { throw new Error('no such table'); } }, 'v@example.com');
  assert.strictEqual(none.of(ipad), ipad, 'a list never fails over a name');
  console.log('  ok  an iPad stored as an iPhone is read as an iPad, and nothing else changes');

  const venue = ({ devices = [], given = [], asked = [] } = {}) => ({
    async query(sql, args) {
      asked.push({ sql, args });
      if (/ALTER TABLE bo_till_names/.test(sql)) return [{}];
      if (/FROM epos_go_devices/.test(sql)) return [reported];
      if (/FROM bo_terminals/.test(sql)) return [devices.map((d) => ({ ...d }))];
      if (/FROM bo_till_names/.test(sql)) return [given];
      if (/GROUP BY o.terminal/.test(sql) && /FROM epos_orders o\s+WHERE o.email = \?\s+GROUP BY/.test(sql)) {
        return [[{ terminal: ipad, sales: 5 }, { terminal: 'iPhone (Vesopa Go) 51B0', sales: 2 }]];
      }
      return [[]];
    },
  });
  const inUse = await terminalsInUse({ pool: venue(), office: 'v@example.com' });
  assert.deepStrictEqual(inUse, [
    { value: ipad, label: 'iPad (Vesopa Go) 0B63', sales: 5 },
    { value: 'iPhone (Vesopa Go) 51B0', label: 'iPhone (Vesopa Go) 51B0', sales: 2 },
  ], 'chosen by the stored name');
  const asked = [];
  const report = await runReport({ pool: venue({ asked }), office: 'v@example.com', siteName: 'Venue', report: 'financial_summary', period: 'today', terminal: ipad });
  assert.strictEqual(report.terminalLabel, 'iPad (Vesopa Go) 0B63');
  assert.ok(asked.some((q) => /o\.terminal = \?/.test(q.sql) && q.args.includes(ipad)), 'its sales are read by the stored name');
  assert.ok(!asked.some((q) => JSON.stringify(q.args || []).includes('iPad (Vesopa Go) 0B63')), 'and never by the shown one');
  console.log('  ok  reports show the iPad and still find its sales');

  // Go gives Terminals its id only: its name comes from its own report.
  const devices = [{ kind: 'go', terminal_no: 3, name: null, device_id: '0b63aa', device_name: null, revoked_at: null }];
  let l = (await tillLabels(venue({ devices }), 'v@example.com')).of(ipad);
  assert.strictEqual(l.label, 'Vesopa Go 3');
  assert.strictEqual(l.ipad, 'iPad (Vesopa Go) 0B63');
  l = (await tillLabels(venue({ devices, given: [{ terminal: ipad, label: 'Terrace', hidden: 0 }] }), 'v@example.com')).of(ipad);
  assert.strictEqual(l.label, 'Terrace', 'a name given in Sites still belongs to it');
  console.log('  ok  a Go device with no name in Terminals is its number in reports');
  console.log('5 passed');
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
