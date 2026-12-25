/**
 * The back office (vesopa_server), through its existing /api/admin routes on
 * ADMIN_SERVICE_KEY. Nothing here is new behaviour in the back office: these
 * are the calls its own Admin screens make.
 */
const { call } = require('../upstream');

const get = (path, as) => call('epos', 'GET', `/api/admin${path}`, { as });
const put = (path, body, as) => call('epos', 'PUT', `/api/admin${path}`, { body, as });
const post = (path, body, as) => call('epos', 'POST', `/api/admin${path}`, { body, as });

// Vesopa AI for the owner (vesopa_server/src/owner_ai.js): read-only.
const insightsQuery = (q) => Object.entries(q || {})
  .filter(([k, v]) => ['source', 'period'].includes(k) && /^[a-z_0-9]{1,32}$/.test(String(v)))
  .map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');

module.exports = {
  insightsBriefing: (as) => call('epos', 'GET', '/api/admin/insights/briefing', { as, timeout: 40000 }),
  insightsAsk: (body, as) => call('epos', 'POST', '/api/admin/insights/ask', { body, as, timeout: 40000 }),
  insightsRecords: (q, as) => get(`/insights/records?${insightsQuery(q)}`, as),
  overview: (as) => get('/overview', as),
  licences: (as) => get('/licences', as),
  limits: (id, as) => get(`/offices/${Number(id)}/licence-limits`, as),
  setLimits: (id, limits, as) => put(`/offices/${Number(id)}/licence-limits`, limits, as),
  issueKey: (id, body, as) => post(`/offices/${Number(id)}/licence-keys`, body, as),
  revokeKey: (keyId, as) => post(`/licence-keys/${Number(keyId)}/revoke`, {}, as),
  modules: (id, as) => get(`/offices/${Number(id)}/modules`, as),
  setModules: (id, modules, as) => put(`/offices/${Number(id)}/modules`, { modules }, as),
  catalogue: (as) => get('/modules', as),
  setModuleCatalogue: (key, body, as) => put(`/modules/${encodeURIComponent(key)}`, body, as),
  holds: (id, as) => get(`/offices/${Number(id)}/holds`, as),
  setHold: (id, item, body, as) => put(`/offices/${Number(id)}/holds/${encodeURIComponent(item)}`, body, as),
  setStatus: (id, status, reason, as) => post(`/offices/${Number(id)}/status`, { status, reason }, as),
  // Which version of each Windows app a venue runs (src/app_updates.js there).
  appVersions: (app, as) => get(`/app-versions?app=${encodeURIComponent(app)}`, as),
  setAppVersion: (app, body, as) => put(`/app-versions/${encodeURIComponent(app)}`, body, as),
  setAppUpdates: (enabled, as) => put('/app-versions-settings', { enabled: !!enabled }, as),
  // Every device of every venue: versions, hardware health and error counts,
  // and their error logs (src/device_health.js there, 2026-11-03).
  // Each venue's terminals: access keys and per-terminal settings (src/terminal_licences.js there).
  providers: (id, as) => get(`/offices/${Number(id)}/payment-providers`, as),
  setProviders: (id, body, as) => put(`/offices/${Number(id)}/payment-providers`, body, as),
  setTerminalProvider: (id, tid, provider, as) => put(`/offices/${Number(id)}/terminals/${Number(tid)}/provider`, { provider }, as),
  goModes: (id, as) => get(`/offices/${Number(id)}/go-modes`, as),
  setGoMode: (id, device, mode, as) => put(`/offices/${Number(id)}/go-modes/${encodeURIComponent(device)}`, { mode }, as),
  printDrives: (id, as) => get(`/offices/${Number(id)}/print-drives`, as),
  addPrintDrive: (id, body, as) => post(`/offices/${Number(id)}/print-drives`, body, as),
  printDriveJobs: (id, drive, as) => get(`/offices/${Number(id)}/print-drives/${Number(drive)}/jobs`, as),
  setPrintDrivePhones: (id, drive, phones, as) => put(`/offices/${Number(id)}/print-drives/${Number(drive)}`, { phones }, as),
  updatePrintDrive: (id, drive, body, as) => put(`/offices/${Number(id)}/print-drives/${Number(drive)}`, body, as),
  removePrintDrive: (id, drive, as) => call('epos', 'DELETE', `/api/admin/offices/${Number(id)}/print-drives/${Number(drive)}`, { as }),
  newPrintDriveLink: (id, drive, as) => post(`/offices/${Number(id)}/print-drives/${Number(drive)}/link`, {}, as),
  printDriveTest: (id, drive, as) => post(`/offices/${Number(id)}/print-drives/${Number(drive)}/test`, {}, as),
  terminals: (id, as) => get(`/offices/${Number(id)}/terminals`, as),
  addTerminal: (id, body, as) => post(`/offices/${Number(id)}/terminals`, body, as),
  terminalSettings: (id, tid, as) => get(`/offices/${Number(id)}/terminals/${Number(tid)}/settings`, as),
  terminalAct: (id, tid, act, as) => post(`/offices/${Number(id)}/terminals/${Number(tid)}/${act}`, {}, as),
  copyTerminal: (id, tid, body, as) => post(`/offices/${Number(id)}/terminals/${Number(tid)}/settings/copy`, body, as),
  fleet: (officeId, as) => get(`/fleet${officeId ? `?office_id=${Number(officeId)}` : ''}`, as),
  fleetLogs: (q, as) => get(`/fleet/logs?${new URLSearchParams(q).toString()}`, as),
  setVenueSelfUpdates: (ids, on, as) => put('/venue-self-updates', { office_ids: ids, on: !!on }, as),
  // Bangladesh merchants (src/bd_merchants.js and venue_features.js there,
  // 2026-12-10): approval after Vesopa's own test payment, every payment
  // checked, refunds and corrections, the daily payouts, feature requests.
  bd: {
    merchants: (status, as) => get(`/bd/merchants${status ? `?status=${encodeURIComponent(status)}` : ''}`, as),
    merchant: (office, as) => get(`/bd/merchants/${encodeURIComponent(office)}`, as),
    testPayment: (office, amountMinor, as) => post(`/bd/merchants/${encodeURIComponent(office)}/test-payment`, { amount_minor: amountMinor }, as),
    decide: (office, approve, note, as) => post(`/bd/merchants/${encodeURIComponent(office)}/${approve ? 'approve' : 'reject'}`, { note }, as),
    ledger: (q, as) => get(`/bd/ledger?${new URLSearchParams(Object.entries(q || {}).filter(([k, v]) => ['office', 'unpaid', 'held'].includes(k) && v)).toString()}`, as),
    verify: (id, note, as) => post(`/bd/ledger/${Number(id)}/verify`, { note }, as),
    adjust: (id, body, as) => post(`/bd/ledger/${Number(id)}/adjust`, body, as),
    refund: (id, body, as) => post(`/bd/ledger/${Number(id)}/refund`, body, as),
    balances: (as) => get('/bd/balances', as),
    alerts: (open, as) => get(`/bd/alerts${open ? '?open=1' : ''}`, as),
    resolveAlert: (id, note, as) => post(`/bd/alerts/${Number(id)}/resolve`, { note }, as),
    payouts: (q, as) => get(`/bd/payouts?${new URLSearchParams(Object.entries(q || {}).filter(([k, v]) => ['office', 'status'].includes(k) && v)).toString()}`, as),
    payout: (id, as) => get(`/bd/payouts/${Number(id)}`, as),
    makePayout: (office, as) => post('/bd/payouts', { office }, as),
    paid: (id, reference, as) => post(`/bd/payouts/${Number(id)}/paid`, { reference }, as),
    runs: (as) => get('/bd/payout-runs', as),
    featureRequests: (q, as) => get(`/bd/feature-requests?${new URLSearchParams(Object.entries(q || {}).filter(([k, v]) => ['office', 'status'].includes(k) && v)).toString()}`, as),
    // The venue's pay sticker (its permanent pay link): svg, or png / pdf as base64.
    sticker: (office, format, as) => call('epos', 'GET', `/api/admin/bd/merchants/${encodeURIComponent(office)}/sticker?format=${encodeURIComponent(format)}`, { as, timeout: 30000 }),
    decideFeature: (id, approve, note, as) => post(`/bd/feature-requests/${Number(id)}/${approve ? 'approve' : 'decline'}`, { note }, as),
  },
  // Vesopa Readers: every device, its keys, what it read, updates over the Wi-Fi (src/reader_admin.js there, 2026-12-25).
  readers: {
    list: (as) => get('/readers', as),
    one: (id, as) => get(`/readers/${encodeURIComponent(id)}`, as),
    live: (id, after, as) => get(`/readers/${encodeURIComponent(id)}/live?after=${Number(after) || 0}`, as),
    register: (id, body, as) => post(`/readers/${encodeURIComponent(id)}/register`, body, as),
    change: (id, body, as) => call('epos', 'PATCH', `/api/admin/readers/${encodeURIComponent(id)}`, { body, as }),
    read: (id, as) => post(`/readers/${encodeURIComponent(id)}/jobs`, { kind: 'read' }, as),
    job: (id, job, as) => get(`/readers/${encodeURIComponent(id)}/jobs/${encodeURIComponent(job)}`, as),
    cancel: (id, job, as) => post(`/readers/${encodeURIComponent(id)}/jobs/${encodeURIComponent(job)}/cancel`, {}, as),
    members: (id, q, as) => get(`/readers/${encodeURIComponent(id)}/members?q=${encodeURIComponent(String(q || '').slice(0, 60))}`, as),
    write: (id, body, as) => post(`/readers/${encodeURIComponent(id)}/write`, body, as),
    update: (id, as) => post(`/readers/${encodeURIComponent(id)}/update`, {}, as),
    updateAll: (as) => post('/readers-update', {}, as),
    setPolicy: (body, as) => put('/readers-policy', body, as),
    putFirmware: (file, manifest, as) => call('epos', 'POST', '/api/admin/readers-firmware', { raw: file, extra: { 'X-Reader-Release': manifest }, as, timeout: 60000 }),
  },
  // What people say about the new back office at /v2/ (src/feedback.js there, 2026-12-09).
  feedback: (q, as) => get(`/feedback?${new URLSearchParams(Object.entries(q || {})
    .filter(([k, v]) => ['office', 'view'].includes(k) && v)).toString()}`, as),
};
