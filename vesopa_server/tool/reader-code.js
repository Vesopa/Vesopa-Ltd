/**
 * A Vesopa Reader pairing code for one venue, from the server itself (owner,
 * 2026-12-07: "put the code yourself in the venue the Vesopa kitchen and
 * connect the terminal properly").
 *
 * Asks this running back office for a code the way Devices > Vesopa Readers
 * does (POST /api/backoffice/readers/code, 6 digits, 15 minutes, once), as a
 * two-minute session of the venue. The repository and the workflow's logs
 * are public, so the code is printed only encrypted to READER_CODE_KEY: the
 * public half of a key held by the Claude session that asked. Nothing is
 * written anywhere.
 *
 *   node tool/reader-code.js [venue contact email]   (default manager@vesopa.co.uk)
 *
 * Run as the app's user in the app's folder, with its .env ("Back office -
 * patch", run reader-code).
 */
require('dotenv').config();

const crypto = require('crypto');
const jwt = require('jsonwebtoken');
const mysql = require('mysql2/promise');

const OFFICE = (process.argv[2] || 'manager@vesopa.co.uk').trim().toLowerCase();
const READER_CODE_KEY = `-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAr62r8CJ71YDhARbI9ooy
S7kIlE4gkftgmWcUXKW6wHflR3gmS7FT+/cQCwTN9H3mByNBxEuolQv+KRWiLT+h
c2pXifoeojxqC6AkSw4OTbcjUf0JpMC6As4Wd7eAsIr26II7l1fiqzorS3eExJT4
eXKSLgJYks3bNyBVoOJ0W9N8KyLclTCCyFG4ewfDlfWodk2Tn6o+9pd1Q3EKtvam
wqN8lC2vugbVZAsBf/yBkP+0qLDWbT/Nw7Ve6n7KP6mugscKxiaz5YUBueSdccjf
COk7Qc5SOUwM1Dymo2SCA+Yx7CBP7OBO4HVmnTOotsasOmtOjopG2REPQcDsbJQO
5QIDAQAB
-----END PUBLIC KEY-----`;

(async () => {
  const pool = mysql.createPool({
    host: process.env.DB_HOST || '127.0.0.1',
    port: Number(process.env.DB_PORT) || 3306,
    user: process.env.DB_USER,
    password: process.env.DB_PASSWORD,
    database: process.env.DB_NAME || 'vesopa_eposdb',
  });
  const [[venue]] = await pool.query('SELECT id, name FROM offices WHERE LOWER(contact_email) = ? LIMIT 1', [OFFICE]);
  await pool.end();
  if (!venue) throw new Error('no venue with that contact email');
  console.log('venue: ' + venue.name);

  const token = jwt.sign(
    { sub: 0, email: OFFICE, name: 'Vesopa Reader set-up', role: 'manager', officeId: venue.id },
    process.env.JWT_SECRET,
    { expiresIn: '2m' },
  );
  const res = await fetch('http://127.0.0.1:' + (process.env.PORT || 4000) + '/api/backoffice/readers/code', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + token },
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok || !/^\d{6}$/.test(String(body.code || ''))) throw new Error('the back office gave no code (' + res.status + ')');
  const sealed = crypto.publicEncrypt(
    { key: READER_CODE_KEY, padding: crypto.constants.RSA_PKCS1_OAEP_PADDING, oaepHash: 'sha256' },
    Buffer.from(body.code),
  );
  console.log('code (encrypted): ' + sealed.toString('base64'));
  console.log('until: ' + body.expires_at);
})().catch((e) => {
  console.error('reader-code stopped: ' + e.message);
  process.exit(1);
});
