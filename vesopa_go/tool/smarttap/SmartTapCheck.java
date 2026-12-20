// Runs SmartTapSession against wallet_sim.js: a full tap, a Generic and a
// Loyalty pass, and a wrong key (refused with 9500). tool/smarttap/check.sh
import com.vesopa.go.smarttap.SmartTapSession;
import java.io.*;
import java.security.*;
import java.security.spec.ECGenParameterSpec;
import java.util.Base64;

public class SmartTapCheck {
  static String tap(KeyPair readerKey, String simPub, String type, String value) throws Exception { return tap(readerKey, simPub, type, value, ""); }
  static String tap(KeyPair readerKey, String simPub, String type, String value, String split) throws Exception {
    Process p = new ProcessBuilder("node", System.getProperty("sim"), simPub, "55414480", "1", value, type, split)
        .redirectError(ProcessBuilder.Redirect.INHERIT).start();
    BufferedWriter w = new BufferedWriter(new OutputStreamWriter(p.getOutputStream()));
    BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()));
    SmartTapSession s = new SmartTapSession(readerKey.getPrivate().getEncoded(), 1, 55414480);
    try {
      if (!SmartTapSession.oseListsSmartTap(x(w, r, SmartTapSession.SELECT_OSE))) throw new Exception("no smart tap in OSE");
      byte[] neg = s.negotiate(x(w, r, SmartTapSession.SELECT_SMART_TAP));
      byte[] get = s.getData(x(w, r, neg));
      byte[] first = x(w, r, get);
      if (SmartTapSession.hasMore(first)) return s.redemptionValue(first, x(w, r, SmartTapSession.GET_ADDITIONAL_DATA));
      return s.redemptionValue(first);
    } finally { p.destroy(); }
  }
  static byte[] x(BufferedWriter w, BufferedReader r, byte[] apdu) throws Exception {
    StringBuilder sb = new StringBuilder(); for (byte b : apdu) sb.append(String.format("%02x", b));
    w.write(sb + "\n"); w.flush();
    String line = r.readLine(); byte[] out = new byte[line.length() / 2];
    for (int i = 0; i < out.length; i++) out[i] = (byte) Integer.parseInt(line.substring(2 * i, 2 * i + 2), 16);
    return out;
  }
  public static void main(String[] a) throws Exception {
    KeyPairGenerator g = KeyPairGenerator.getInstance("EC"); g.initialize(new ECGenParameterSpec("secp256r1"));
    KeyPair key = g.generateKeyPair(), other = g.generateKeyPair();
    String pub = Base64.getEncoder().encodeToString(key.getPublic().getEncoded());
    int fails = 0;
    for (int i = 0; i < 20; i++) { // random keys: odd and even y on both sides
      String v = tap(key, pub, i % 2 == 0 ? "gr" : "ly", "PRFC-0000" + i);
      if (!v.equals("PRFC-0000" + i)) { System.out.println("FAIL value " + v); fails++; }
    }
    System.out.println("20 taps, Generic and Loyalty: " + (fails == 0 ? "ok" : fails + " failed"));
    String split = tap(key, pub, "gr", "PRFC-SPLIT", "split");
    System.out.println("answer in two parts (91 00): " + (split.equals("PRFC-SPLIT") ? "ok" : "FAIL " + split));
    if (!split.equals("PRFC-SPLIT")) fails++;
    try { tap(other, pub, "gr", "x"); System.out.println("FAIL wrong key accepted"); fails++; }
    catch (SmartTapSession.SmartTapException e) { System.out.println("wrong key refused: " + e.getMessage()); }
    if (fails > 0) System.exit(1);
  }
}
