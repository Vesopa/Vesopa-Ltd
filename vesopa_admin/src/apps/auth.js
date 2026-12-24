/**
 * auth.vesopa.com's venue access API (vesopa_auth/src/venue_access.js), with
 * admin.vesopa.com's own client credentials: the same id and secret it signs
 * people in with. Only this client may call it.
 */
const https = require('https');
const http = require('http');
const config = require('../config');

function connected() {
  return !!(config.AUTH_ISSUER && config.AUTH_CLIENT_ID && config.AUTH_CLIENT_SECRET);
}

function venueAccess(body, timeout = 15000) {
  if (!connected()) return Promise.reject(new Error('admin.vesopa.com has no auth.vesopa.com client credentials.'));
  const payload = JSON.stringify(body);
  const basic = Buffer.from(`${encodeURIComponent(config.AUTH_CLIENT_ID)}:${encodeURIComponent(config.AUTH_CLIENT_SECRET)}`).toString('base64');
  const u = new URL(`${config.AUTH_ISSUER}/api/app/venue-access`);
  return new Promise((resolve, reject) => {
    const req = (u.protocol === 'https:' ? https : http).request(u, {
      method: 'POST',
      timeout,
      headers: {
        Authorization: `Basic ${basic}`,
        Accept: 'application/json',
        'Content-Type': 'application/json',
        'Content-Length': Buffer.byteLength(payload),
      },
    }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        let json = null;
        try { json = JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { /* not JSON */ }
        if (res.statusCode >= 400) {
          return reject(new Error(`auth.vesopa.com: ${(json && (json.error_description || json.error)) || `answered ${res.statusCode}`}`));
        }
        return resolve(json);
      });
      res.on('error', reject);
    });
    req.on('timeout', () => req.destroy(new Error('auth.vesopa.com did not answer in time')));
    req.on('error', reject);
    req.end(payload);
  });
}

module.exports = {
  connected,
  status: (emails) => venueAccess({ action: 'status', emails }).then((r) => r.people || []),
  grant: (email, actor) => venueAccess({ action: 'grant', email, actor }).then((r) => r.person),
  remove: (email, actor) => venueAccess({ action: 'remove', email, actor }).then((r) => r.person),
};
