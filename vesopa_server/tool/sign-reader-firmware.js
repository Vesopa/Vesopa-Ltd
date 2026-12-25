'use strict';

/**
 * Signs a Vesopa Reader firmware build, ready for updates over the Wi-Fi.
 *
 *   node vesopa_server/tool/sign-reader-firmware.js <vesopa_reader.ino.bin> <folder for the two files> ["What is new"]
 *
 * The key comes from READER_FIRMWARE_SIGNING_KEY (the "Vesopa Reader - sign a
 * release" workflow: a secret of the "App Store Connect API" environment) or from the
 * file READER_FIRMWARE_KEY_FILE names. It is never printed. The same release as
 * vesopa_go/vesopa_reader/tool/release_firmware.py makes, with nothing but
 * Node's own crypto, so no outside package is ever near the key.
 *
 * The two files are written by the back office's own check (reader_firmware.js
 * put): signed with any other key, or not a whole reader program, and nothing
 * is written.
 */

const crypto = require('node:crypto');
const fs = require('node:fs');
const { firmwareStore, signedText, PUBLIC_KEY } = require('../src/reader_firmware');
const { pkcs8Of } = require('../src/go_smart_tap');

/** Writes the .bin and latest.json into `out`; { version, size, sha256, file }. Throws when it will not do. */
function signRelease({ data, key, notes = '', out, publicKey = PUBLIC_KEY, now = () => new Date() }) {
  const der = pkcs8Of(key);
  if (!der) throw new Error('READER_FIRMWARE_SIGNING_KEY is not a P-256 private key. Paste the whole .pem file, with its BEGIN and END lines.');
  const marks = new Set([...data.toString('latin1').matchAll(/vesopa-reader-fw:(\d{1,4}\.\d{1,4}\.\d{1,4})\0/g)].map((m) => m[1]));
  if (marks.size !== 1) throw new Error('That is not one Vesopa Reader program (use vesopa_reader.ino.bin).');
  const [version] = marks;
  const m = { version, size: data.length, sha256: crypto.createHash('sha256').update(data).digest('hex'), notes: String(notes).slice(0, 300), released_at: `${now().toISOString().slice(0, 19)}Z` };
  m.sig = crypto.sign('sha256', Buffer.from(signedText(m)), { key: Buffer.from(der, 'base64'), format: 'der', type: 'pkcs8' }).toString('base64');
  const done = firmwareStore({ dir: out, publicKey }).put(m, data);
  if (done.error) throw new Error(done.error === 'Not signed by Vesopa, so no reader would take it.' ? 'That key is not the one the readers hold, so no reader would take this release.' : done.error);
  return { version, size: m.size, sha256: m.sha256, file: `vesopa-reader-${version}.bin` };
}

if (require.main === module) {
  const [bin, out, notes] = process.argv.slice(2);
  try {
    if (!bin || !out) throw new Error('Which program, and where to put the two files?');
    const key = process.env.READER_FIRMWARE_SIGNING_KEY || (process.env.READER_FIRMWARE_KEY_FILE ? fs.readFileSync(process.env.READER_FIRMWARE_KEY_FILE, 'utf8') : '');
    if (!key) throw new Error('READER_FIRMWARE_SIGNING_KEY is not set.');
    const r = signRelease({ data: fs.readFileSync(bin), key, notes, out });
    console.log(`signed ${r.version}: ${r.size} bytes, sha256 ${r.sha256}`);
    console.log(`${r.file} and latest.json: upload both in admin.vesopa.com > Readers`);
  } catch (e) {
    console.error(`not signed: ${e.message}`);
    process.exitCode = 1;
  }
}

module.exports = { signRelease };
