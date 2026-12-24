'use strict';
// A Google Wallet phone answering Smart Tap, written from Google's sample
// terminal (what it sends and how it decrypts), for testing SmartTapSession
// off the phone. One APDU per line on stdin, hex; one answer per line out.
// argv: <reader public key, base64 SPKI> <collector id> <key version> <value> <pass type>
const crypto = require('crypto');
const readline = require('readline');
const [pubB64, collector, version, value, passType = 'gr', split = ''] = process.argv.slice(2);
let rest = null;
const readerPub = crypto.createPublicKey({ key: Buffer.from(pubB64, 'base64'), format: 'der', type: 'spki' });
const u32 = (n) => { const b = Buffer.alloc(4); b.writeUInt32BE(Number(n)); return b; };

function rec(type, payload, id = '') {
  return { type: Buffer.from(type), id: Buffer.from(id), payload };
}
function msg(...rs) {
  return Buffer.concat(rs.map((r, i) => {
    const sr = r.payload.length < 256;
    let h = 0x04 | (i === 0 ? 0x80 : 0) | (i === rs.length - 1 ? 0x40 : 0) | (sr ? 0x10 : 0) | (r.id.length ? 0x08 : 0);
    const parts = [Buffer.from([h, r.type.length]), sr ? Buffer.from([r.payload.length]) : u32(r.payload.length)];
    if (r.id.length) parts.push(Buffer.from([r.id.length]));
    parts.push(r.type, r.id, r.payload);
    return Buffer.concat(parts);
  }));
}
function parse(b) {
  const out = []; let i = 0;
  while (i < b.length) {
    const h = b[i++]; const tl = b[i++];
    let pl; if (h & 0x10) pl = b[i++]; else { pl = b.readUInt32BE(i); i += 4; }
    const il = h & 0x08 ? b[i++] : 0;
    const type = b.slice(i, i += tl).toString(); const id = b.slice(i, i += il).toString();
    out.push({ type, id, payload: b.slice(i, i += pl) });
    if (h & 0x40) break;
  }
  return out;
}
const find = (rs, t) => { const r = rs.find((x) => x.type === t); if (!r) throw new Error('no ' + t); return r; };
const OK = Buffer.from([0x90, 0x00]);
const data = (apdu) => apdu.slice(5, 5 + apdu[4]);

const mobileNonce = crypto.randomBytes(32);
const eph = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const ecdh = crypto.createECDH('prime256v1');
ecdh.setPrivateKey(eph.privateKey.export({ format: 'jwk' }).d, 'base64url');
const dpk = ecdh.getPublicKey(null, 'compressed');
let s = {};

function answer(apdu) {
  const hex = apdu.toString('hex').toUpperCase();
  if (hex.startsWith('00A404000A4F53452E5641532E3031')) {
    return Buffer.concat([Buffer.from('6F1A' + 'A000000476D0000111' + '00', 'hex'), OK]);
  }
  if (hex.startsWith('00A4040009A000000476D0000111')) {
    return Buffer.concat([Buffer.from([0, 0, 0, 1]), msg(rec('mdn', Buffer.concat([Buffer.from([4]), mobileNonce]))), OK]);
  }
  if (hex.startsWith('90530000')) {
    const ngr = find(parse(data(apdu)), 'ngr');
    const inner = parse(ngr.payload.slice(2));
    const ses = find(inner, 'ses').payload; const cpr = find(inner, 'cpr').payload;
    const tn = cpr.slice(0, 32); const live = cpr[32]; const tEph = cpr.slice(33, 66); const kv = cpr.slice(66, 70);
    const nested = parse(cpr.slice(70));
    const sig = find(nested, 'sig').payload.slice(1); const cld = find(nested, 'cld').payload.slice(1);
    if (live !== 1) throw new Error('live auth byte');
    if (kv.readUInt32BE(0) !== Number(version)) return Buffer.from([0x95, 0x00]);
    if (cld.readUInt32BE(0) !== Number(collector)) return Buffer.from([0x95, 0x00]);
    const v = crypto.createVerify('SHA256'); v.update(Buffer.concat([tn, mobileNonce, cld, tEph]));
    if (!v.verify(readerPub, sig)) return Buffer.from([0x95, 0x00]);
    s = { sessionId: ses.slice(0, 8), tn, tEph, sig, cld };
    const out = rec('nrs', msg(rec('ses', Buffer.concat([s.sessionId, Buffer.from([1, 1])])), rec('dpk', dpk)));
    return Buffer.concat([msg(out), OK]);
  }
  if (hex.startsWith('90500000')) {
    const srq = find(parse(data(apdu)), 'srq');
    const inner = parse(srq.payload.slice(2));
    const ses = find(inner, 'ses').payload;
    if (!ses.slice(0, 8).equals(s.sessionId) || ses[8] !== 2) throw new Error('session/sequence');
    const mer = parse(find(inner, 'mer').payload); if (!find(mer, 'cld').payload.slice(1).equals(s.cld)) throw new Error('mer');
    const plain = msg(rec('asv', msg(
      rec('i', Buffer.from([4, 1, 1, 2, 3, 4])),
      rec(passType, msg(rec('oid', Buffer.from([4, 9, 9])), rec('n', Buffer.concat([Buffer.from([4]), Buffer.from(value)]), 'n'))),
    )));
    const shared = ecdh.computeSecret(s.tEph);
    const info = Buffer.concat([s.tn, mobileNonce, s.cld, s.tEph, s.sig]);
    const okm = Buffer.from(crypto.hkdfSync('sha256', shared, dpk, info, 48));
    const iv = crypto.randomBytes(12);
    const c = crypto.createCipheriv('aes-128-ctr', okm.slice(0, 16), Buffer.concat([iv, Buffer.alloc(4)]));
    const ct = Buffer.concat([c.update(plain), c.final()]);
    const mac = crypto.createHmac('sha256', okm.slice(16, 48)).update(Buffer.concat([iv, ct])).digest();
    const reb = rec('reb', Buffer.concat([Buffer.from([0]), iv, ct, mac]));
    const whole = msg(rec('srs', msg(rec('ses', Buffer.concat([s.sessionId, Buffer.from([3, 1])])), reb)));
    if (split) { rest = whole.slice(40); return Buffer.concat([whole.slice(0, 40), Buffer.from([0x91, 0x00])]); }
    return Buffer.concat([whole, OK]);
  }
  if (hex === '90C0000000') {
    const r = rest; rest = null; return Buffer.concat([r, OK]);
  }
  return Buffer.from([0x6A, 0x82]);
}

readline.createInterface({ input: process.stdin }).on('line', (line) => {
  try { process.stdout.write(answer(Buffer.from(line.trim(), 'hex')).toString('hex') + '\n'); }
  catch (e) { process.stderr.write('sim: ' + e.message + '\n'); process.stdout.write('6f00\n'); }
});
