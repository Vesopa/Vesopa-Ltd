/*
 * Google Wallet Smart Tap 2.1, the reader's side, for Vesopa Go on Android.
 *
 * Ported from Google's Apache-2.0 sample terminal (google-pay/smart-tap-sample-app,
 * mirrored at kmandalas/smart-tap-sample-app), with the pass types of
 * kormax/android-universal-reader (Apache-2.0): Pontardawe RFC's members' card
 * is a Generic pass ("gr"), which the sample, reading Loyalty ("ly") only,
 * would miss. Only the platform's own crypto (JCA) is used, and NDEF is built
 * here, so this class runs on any JVM and is tested off the phone
 * (vesopa_go/tool/smarttap/).
 *
 * One tap, four APDUs: SELECT OSE (optional), SELECT SMART TAP 2,
 * NEGOTIATE SECURE SMART TAP SESSIONS (signed with the collector's long-term
 * key), GET SMART TAP DATA (answered encrypted: ECDH with the handset's
 * ephemeral key, HKDF-SHA256, AES-128-CTR, HMAC-SHA256).
 */
package com.vesopa.go.smarttap;

import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.security.spec.ECPoint;
import java.security.spec.ECPublicKeySpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import javax.crypto.Cipher;
import javax.crypto.KeyAgreement;
import javax.crypto.Mac;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.SecretKeySpec;

public final class SmartTapSession {

  /** SELECT OSE.VAS.01: lists the wallet's applications. */
  public static final byte[] SELECT_OSE = hex("00A404000A4F53452E5641532E303100");
  /** SELECT A0000004 76D00001 11: Smart Tap 2. */
  public static final byte[] SELECT_SMART_TAP = hex("00A4040009A000000476D000011100");

  /** GET ADDITIONAL SMART TAP DATA: the rest of an answer that ended 91 00. */
  public static final byte[] GET_ADDITIONAL_DATA = hex("90C0000000");

  private static final byte[] NEGOTIATE_PREFIX = hex("90530000");
  private static final byte[] GET_DATA_PREFIX = hex("90500000");
  /** All services: the card may be a Loyalty or a Generic pass. */
  private static final byte SERVICE_ALL = 0x00;
  /** The pass records a redemption value can sit in (kormax SmartTapNdefType.OBJECTS). */
  private static final List<String> PASS_TYPES =
      Arrays.asList("ly", "gr", "gp", "of", "gc", "et", "fl", "tr", "pl");

  private final PrivateKey longTermKey;
  private final byte[] keyVersion;
  private final byte[] collectorId;
  private final SecureRandom random = new SecureRandom();

  private byte[] mobileNonce;
  private byte[] sessionId;
  private byte[] terminalNonce;
  private KeyPair ephemeral;
  private byte[] ephemeralCompressed;
  private byte[] signature;
  private byte[] collectorRecordBytes;
  private byte[] mobileEphemeral;
  private int sequence;

  /**
   * @param pkcs8 the collector's long-term P-256 private key, PKCS#8 DER
   * @param keyVersion the key's version in the Google Pay & Wallet Console
   * @param collectorId the Collector ID the console shows
   */
  public SmartTapSession(byte[] pkcs8, long keyVersion, long collectorId) throws Exception {
    this.longTermKey = KeyFactory.getInstance("EC").generatePrivate(new PKCS8EncodedKeySpec(pkcs8));
    this.keyVersion = u32(keyVersion);
    this.collectorId = u32(collectorId);
  }

  /** True if SELECT OSE's answer lists Smart Tap 2 (a Google Wallet phone). */
  public static boolean oseListsSmartTap(byte[] answer) {
    if (!ok(answer)) return false;
    byte[] aid = hex("A000000476D0000111");
    outer:
    for (int i = 0; i + aid.length <= answer.length; i++) {
      for (int j = 0; j < aid.length; j++) if (answer[i + j] != aid[j]) continue outer;
      return true;
    }
    return false;
  }

  /** From SELECT SMART TAP's answer to the NEGOTIATE command. */
  public byte[] negotiate(byte[] selectAnswer) throws Exception {
    if (!ok(selectAnswer)) throw new SmartTapException("Smart Tap not selected: " + status(selectAnswer));
    // Two bytes minimum version, two maximum, then an NDEF message whose first
    // record carries the handset's nonce after a format byte.
    List<Record> mdn = Record.parse(Arrays.copyOfRange(selectAnswer, 4, selectAnswer.length - 2));
    if (mdn.isEmpty()) throw new SmartTapException("No handset nonce");
    byte[] p = mdn.get(0).payload;
    mobileNonce = Arrays.copyOfRange(p, 1, p.length);

    KeyPairGenerator gen = KeyPairGenerator.getInstance("EC");
    gen.initialize(new ECGenParameterSpec("secp256r1"), random);
    ephemeral = gen.generateKeyPair();
    ephemeralCompressed = compress((ECPublicKey) ephemeral.getPublic());
    terminalNonce = bytes(32);
    sessionId = bytes(8);

    Signature s = Signature.getInstance("SHA256withECDSA");
    s.initSign(longTermKey);
    s.update(terminalNonce);
    s.update(mobileNonce);
    s.update(collectorId);
    s.update(ephemeralCompressed);
    signature = s.sign();

    Record session = new Record("ses", cat(sessionId, new byte[] {1, 1}));
    Record sig = new Record("sig", cat(new byte[] {4}, signature));
    Record collector = new Record("cld", cat(new byte[] {4}, collectorId));
    collectorRecordBytes = Record.message(collector);
    Record cpr = new Record("cpr", cat(terminalNonce, new byte[] {1}, ephemeralCompressed, keyVersion,
        Record.message(sig, collector)));
    Record ngr = new Record("ngr", cat(new byte[] {0, 1}, Record.message(session, cpr)));
    return apdu(NEGOTIATE_PREFIX, Record.message(ngr));
  }

  /** From NEGOTIATE's answer to the GET DATA command. */
  public byte[] getData(byte[] negotiateAnswer) throws Exception {
    String st = status(negotiateAnswer);
    if (st.equals("9500")) throw new SmartTapException("The wallet refused our Smart Tap key (9500)");
    if (!st.equals("9000")) throw new SmartTapException("Negotiate failed: " + st);
    Record nrs = Record.find(Record.parse(body(negotiateAnswer)), "nrs");
    if (nrs == null) throw new SmartTapException("No negotiate response");
    for (Record r : Record.parse(nrs.payload)) {
      if (r.is("ses")) sequence = r.payload[8] & 0xFF;
      if (r.is("dpk")) mobileEphemeral = r.payload;
    }
    if (mobileEphemeral == null) throw new SmartTapException("No handset key");

    Record session = new Record("ses", cat(sessionId, new byte[] {(byte) (sequence + 1), 1}));
    Record merchant = new Record("mer", collectorRecordBytes);
    Record str = new Record("str", new byte[] {SERVICE_ALL});
    Record slr = new Record("slr", Record.message(str));
    Record srq = new Record("srq", cat(new byte[] {0, 1}, Record.message(session, merchant, slr)));
    return apdu(GET_DATA_PREFIX, Record.message(srq));
  }

  /** True if the answer ended 91 00: send GET_ADDITIONAL_DATA for the rest (Zebra cert fork). */
  public static boolean hasMore(byte[] answer) {
    return answer != null && answer.length >= 2 && answer[answer.length - 2] == (byte) 0x91 && answer[answer.length - 1] == 0;
  }

  /**
   * From GET DATA's answer, and any GET ADDITIONAL DATA answers after it, to
   * the pass's smartTapRedemptionValue.
   */
  public String redemptionValue(byte[]... answers) throws Exception {
    ByteArrayOutputStream all = new ByteArrayOutputStream();
    for (byte[] answer : answers) {
      String st = status(answer);
      if (!st.startsWith("9")) throw new SmartTapException("Get data failed: " + st);
      byte[] b = body(answer);
      all.write(b, 0, b.length);
    }
    Record srs = Record.find(Record.parse(all.toByteArray()), "srs");
    if (srs == null) throw new SmartTapException("No service response");
    Record reb = Record.find(Record.parse(srs.payload), "reb");
    if (reb == null) throw new SmartTapException("No record bundle");
    byte flags = reb.payload[0];
    if (flags == 2 || flags == 3) throw new SmartTapException("Compressed payload not supported");
    byte[] plain = decrypt(Arrays.copyOfRange(reb.payload, 1, reb.payload.length));
    for (Record asv : Record.parse(plain)) {
      if (!asv.is("asv")) continue;
      for (Record pass : Record.parse(asv.payload)) {
        if (!PASS_TYPES.contains(pass.typeString()) && !PASS_TYPES.contains(pass.idString())) continue;
        for (Record r : Record.parse(pass.payload)) {
          if (r.is("n") || "n".equals(r.idString())) {
            return new String(Arrays.copyOfRange(r.payload, 1, r.payload.length), StandardCharsets.UTF_8);
          }
        }
      }
    }
    throw new SmartTapException("No pass with a redemption value");
  }

  private byte[] decrypt(byte[] enc) throws Exception {
    if (enc.length < 12 + 32) throw new SmartTapException("Payload too short");
    KeyAgreement ka = KeyAgreement.getInstance("ECDH");
    ka.init(ephemeral.getPrivate());
    ka.doPhase(decompress(mobileEphemeral), true);
    byte[] shared = ka.generateSecret();
    byte[] info = cat(terminalNonce, mobileNonce, collectorId, ephemeralCompressed, signature);
    byte[] okm = hkdf(shared, mobileEphemeral, info, 48);
    byte[] aesKey = Arrays.copyOfRange(okm, 0, 16);
    byte[] macKey = Arrays.copyOfRange(okm, 16, 48);
    byte[] iv = Arrays.copyOfRange(enc, 0, 12);
    byte[] ct = Arrays.copyOfRange(enc, 12, enc.length - 32);
    byte[] tag = Arrays.copyOfRange(enc, enc.length - 32, enc.length);
    Mac mac = Mac.getInstance("HmacSHA256");
    mac.init(new SecretKeySpec(macKey, "HmacSHA256"));
    if (!MessageDigest.isEqual(tag, mac.doFinal(cat(iv, ct)))) throw new SmartTapException("Bad MAC");
    Cipher c = Cipher.getInstance("AES/CTR/NoPadding");
    c.init(Cipher.DECRYPT_MODE, new SecretKeySpec(aesKey, "AES"), new IvParameterSpec(cat(iv, new byte[4])));
    return c.doFinal(ct);
  }

  // ---- helpers ----

  static byte[] hkdf(byte[] ikm, byte[] salt, byte[] info, int length) throws Exception {
    Mac mac = Mac.getInstance("HmacSHA256");
    mac.init(new SecretKeySpec(salt, "HmacSHA256"));
    byte[] prk = mac.doFinal(ikm);
    mac.init(new SecretKeySpec(prk, "HmacSHA256"));
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    byte[] t = new byte[0];
    for (int i = 1; out.size() < length; i++) {
      mac.update(t);
      mac.update(info);
      mac.update((byte) i);
      t = mac.doFinal();
      out.write(t);
    }
    return Arrays.copyOf(out.toByteArray(), length);
  }

  static byte[] compress(ECPublicKey key) {
    ECPoint w = key.getW();
    byte[] x = fixed(w.getAffineX(), 32);
    return cat(new byte[] {(byte) (w.getAffineY().testBit(0) ? 3 : 2)}, x);
  }

  static PublicKey decompress(byte[] point) throws Exception {
    KeyPairGenerator gen = KeyPairGenerator.getInstance("EC");
    gen.initialize(new ECGenParameterSpec("secp256r1"));
    ECParameterSpec spec = ((ECPublicKey) gen.generateKeyPair().getPublic()).getParams();
    BigInteger x, y;
    if (point.length == 65 && point[0] == 4) {
      x = new BigInteger(1, Arrays.copyOfRange(point, 1, 33));
      y = new BigInteger(1, Arrays.copyOfRange(point, 33, 65));
    } else if (point.length == 33 && (point[0] == 2 || point[0] == 3)) {
      BigInteger p = ((java.security.spec.ECFieldFp) spec.getCurve().getField()).getP();
      x = new BigInteger(1, Arrays.copyOfRange(point, 1, 33));
      BigInteger rhs = x.pow(3).add(spec.getCurve().getA().multiply(x)).add(spec.getCurve().getB()).mod(p);
      y = rhs.modPow(p.add(BigInteger.ONE).shiftRight(2), p);
      if (!y.modPow(BigInteger.valueOf(2), p).equals(rhs)) throw new SmartTapException("Point not on curve");
      if (y.testBit(0) != (point[0] == 3)) y = p.subtract(y);
    } else {
      throw new SmartTapException("Bad handset key");
    }
    return KeyFactory.getInstance("EC").generatePublic(new ECPublicKeySpec(new ECPoint(x, y), spec));
  }

  private static byte[] apdu(byte[] prefix, byte[] data) throws SmartTapException {
    if (data.length > 255) throw new SmartTapException("Command too long");
    return cat(prefix, new byte[] {(byte) data.length}, data, new byte[] {0});
  }

  static boolean ok(byte[] r) {
    return r != null && r.length >= 2 && r[r.length - 2] == (byte) 0x90 && r[r.length - 1] == 0;
  }

  static String status(byte[] r) {
    if (r == null || r.length < 2) return "none";
    return String.format("%02X%02X", r[r.length - 2], r[r.length - 1]);
  }

  private static byte[] body(byte[] r) {
    return Arrays.copyOfRange(r, 0, r.length - 2);
  }

  private byte[] bytes(int n) {
    byte[] b = new byte[n];
    random.nextBytes(b);
    return b;
  }

  static byte[] u32(long v) {
    return new byte[] {(byte) (v >>> 24), (byte) (v >>> 16), (byte) (v >>> 8), (byte) v};
  }

  private static byte[] fixed(BigInteger v, int len) {
    byte[] b = v.toByteArray();
    if (b.length == len) return b;
    byte[] out = new byte[len];
    if (b.length > len) System.arraycopy(b, b.length - len, out, 0, len);
    else System.arraycopy(b, 0, out, len - b.length, b.length);
    return out;
  }

  static byte[] cat(byte[]... parts) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (byte[] p : parts) out.write(p, 0, p.length);
    return out.toByteArray();
  }

  static byte[] hex(String s) {
    byte[] b = new byte[s.length() / 2];
    for (int i = 0; i < b.length; i++) b[i] = (byte) Integer.parseInt(s.substring(2 * i, 2 * i + 2), 16);
    return b;
  }

  /** An NDEF record, external type, as android.nfc.NdefRecord writes one. */
  static final class Record {
    final byte tnf;
    final byte[] type;
    final byte[] id;
    final byte[] payload;

    Record(String type, byte[] payload) {
      this((byte) 4, type.getBytes(StandardCharsets.US_ASCII), new byte[0], payload);
    }

    Record(byte tnf, byte[] type, byte[] id, byte[] payload) {
      this.tnf = tnf;
      this.type = type;
      this.id = id;
      this.payload = payload;
    }

    boolean is(String t) {
      return typeString().equals(t);
    }

    String typeString() {
      return new String(type, StandardCharsets.US_ASCII);
    }

    String idString() {
      return new String(id, StandardCharsets.US_ASCII);
    }

    static Record find(List<Record> rs, String t) {
      for (Record r : rs) if (r.is(t)) return r;
      return null;
    }

    static byte[] message(Record... rs) {
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      for (int i = 0; i < rs.length; i++) {
        Record r = rs[i];
        boolean sr = r.payload.length < 256;
        int h = r.tnf & 0x07;
        if (i == 0) h |= 0x80;
        if (i == rs.length - 1) h |= 0x40;
        if (sr) h |= 0x10;
        if (r.id.length > 0) h |= 0x08;
        out.write(h);
        out.write(r.type.length);
        if (sr) out.write(r.payload.length);
        else out.write(u32(r.payload.length), 0, 4);
        if (r.id.length > 0) out.write(r.id.length);
        out.write(r.type, 0, r.type.length);
        out.write(r.id, 0, r.id.length);
        out.write(r.payload, 0, r.payload.length);
      }
      return out.toByteArray();
    }

    static List<Record> parse(byte[] b) throws SmartTapException {
      List<Record> out = new ArrayList<>();
      int i = 0;
      try {
        while (i < b.length) {
          int h = b[i++] & 0xFF;
          if ((h & 0x20) != 0) throw new SmartTapException("Chunked NDEF not supported");
          int typeLen = b[i++] & 0xFF;
          long payLen;
          if ((h & 0x10) != 0) payLen = b[i++] & 0xFF;
          else {
            payLen = ((long) (b[i] & 0xFF) << 24) | ((b[i + 1] & 0xFF) << 16) | ((b[i + 2] & 0xFF) << 8) | (b[i + 3] & 0xFF);
            i += 4;
          }
          int idLen = (h & 0x08) != 0 ? b[i++] & 0xFF : 0;
          if (payLen > b.length) throw new SmartTapException("Bad NDEF length");
          byte[] type = Arrays.copyOfRange(b, i, i + typeLen);
          i += typeLen;
          byte[] id = Arrays.copyOfRange(b, i, i + idLen);
          i += idLen;
          byte[] payload = Arrays.copyOfRange(b, i, i + (int) payLen);
          i += (int) payLen;
          if (i > b.length) throw new SmartTapException("Truncated NDEF");
          out.add(new Record((byte) (h & 0x07), type, id, payload));
          if ((h & 0x40) != 0) break;
        }
      } catch (ArrayIndexOutOfBoundsException e) {
        throw new SmartTapException("Truncated NDEF");
      }
      return out;
    }
  }

  public static final class SmartTapException extends Exception {
    public SmartTapException(String m) {
      super(m);
    }
  }
}
