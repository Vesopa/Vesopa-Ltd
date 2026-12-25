'use strict';

// Signing a Vesopa Reader release (tool/sign-reader-firmware.js): what it makes is offered by the
// server, any form of the key works, and with another key or a wrong file nothing is written.

const test = require('node:test');
const assert = require('node:assert');
const { spawnSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const { signRelease } = require('../tool/sign-reader-firmware');
const { firmwareStore } = require('../src/reader_firmware');

const pair = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
const other = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
const program = (v) => Buffer.concat([Buffer.from([0xe9]), crypto.randomBytes(4000), Buffer.from(`vesopa-reader-fw:${v}\0`)]);
const folder = (t) => { const d = fs.mkdtempSync(path.join(os.tmpdir(), 'reader-sign-')); t.after(() => fs.rmSync(d, { recursive: true, force: true })); return path.join(d, 'out'); };

test('a signed release is one the server offers, whichever way the key was pasted', (t) => {
  const pem = pair.privateKey.export({ type: 'pkcs8', format: 'pem' });
  for (const key of [pem, pair.privateKey.export({ type: 'sec1', format: 'pem' }), pem.replace(/\n/g, '\r\n'), pem.replace(/\n/g, '\\n'), `\n${pem}\n`]) {
    const out = folder(t);
    const r = signRelease({ data: program('0.12.0'), key, notes: 'Google Wallet', out, publicKey: pair.publicKey });
    assert.deepEqual([r.version, r.file, fs.readdirSync(out).sort()], ['0.12.0', 'vesopa-reader-0.12.0.bin', ['latest.json', 'vesopa-reader-0.12.0.bin', 'vesopa-reader-0.12.0.json']]);
    const latest = firmwareStore({ dir: out, publicKey: pair.publicKey }).latest();
    assert.deepEqual([latest.version, latest.notes, latest.sha256], ['0.12.0', 'Google Wallet', r.sha256]);
  }
});

test('another key, no key, or not a reader program: nothing is written', (t) => {
  const key = pair.privateKey.export({ type: 'pkcs8', format: 'pem' });
  const out = folder(t);
  assert.throws(() => signRelease({ data: program('0.12.0'), key: other.privateKey.export({ type: 'pkcs8', format: 'pem' }), out, publicKey: pair.publicKey }), /not the one the readers hold/);
  assert.throws(() => signRelease({ data: program('0.12.0'), key: pair.publicKey.export({ type: 'spki', format: 'pem' }), out, publicKey: pair.publicKey }), /not a P-256 private key/);
  assert.throws(() => signRelease({ data: crypto.randomBytes(4000), key, out, publicKey: pair.publicKey }), /not one Vesopa Reader program/);
  assert.throws(() => signRelease({ data: Buffer.concat([program('0.12.0'), program('0.13.0')]), key, out, publicKey: pair.publicKey }), /not one/);
  assert.throws(() => signRelease({ data: program('0.12.0').fill(0, 0, 1), key, out, publicKey: pair.publicKey }), /not a reader program/);
  assert.equal(fs.existsSync(out), false);
});

test('run by the workflow: a key that is not Vesopa\'s is refused, and never printed', (t) => {
  const out = folder(t);
  const bin = `${out}.bin`;
  fs.writeFileSync(bin, program('0.12.0'));
  const key = other.privateKey.export({ type: 'pkcs8', format: 'pem' });
  const r = spawnSync(process.execPath, [path.join(__dirname, '..', 'tool', 'sign-reader-firmware.js'), bin, out, 'x'], { env: { ...process.env, READER_FIRMWARE_SIGNING_KEY: key }, encoding: 'utf8' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /not the one the readers hold/);
  assert.ok(!(r.stdout + r.stderr).includes(key.split('\n')[1]));
  assert.equal(fs.existsSync(out), false);
});
