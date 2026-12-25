/// How this till takes updates (Settings, Updates; owner, 2026-11-07): on or
/// off, installed by itself between sales, asked first, and a short "What's
/// new" after an update. admin.vesopa.com decides the version and can still
/// say Install now, at a time, or force: that always wins over these.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/constants.dart' show VesopaBrand;

class UpdatePrefs {
  const UpdatePrefs({
    this.enabled = true,
    this.automatic = false,
    this.ask = true,
    this.whatsNew = true,
  });

  /// Updates offered at all. Off: nothing is asked or installed, unless admin
  /// says Install now, at a time, or force.
  final bool enabled;

  /// Install by itself at the next quiet moment between sales, with a short
  /// countdown, rather than asking.
  final bool automatic;

  /// Ask "Update now / On next start". Off (and not automatic): the update is
  /// downloaded and put in on the next start, without a question.
  final bool ask;

  /// After an update, a short list of what is new.
  final bool whatsNew;

  UpdatePrefs copyWith({bool? enabled, bool? automatic, bool? ask, bool? whatsNew}) => UpdatePrefs(
        enabled: enabled ?? this.enabled,
        automatic: automatic ?? this.automatic,
        ask: ask ?? this.ask,
        whatsNew: whatsNew ?? this.whatsNew,
      );
}

final updatePrefsProvider = NotifierProvider<UpdatePrefsStore, UpdatePrefs>(UpdatePrefsStore.new);

class UpdatePrefsStore extends Notifier<UpdatePrefs> {
  static const _k = 'vesopa_update_';

  @override
  UpdatePrefs build() {
    Future(() async {
      try {
        final p = await SharedPreferences.getInstance();
        state = UpdatePrefs(
          enabled: p.getBool('${_k}enabled') ?? true,
          automatic: p.getBool('${_k}automatic') ?? false,
          ask: p.getBool('${_k}ask') ?? true,
          whatsNew: p.getBool('${_k}whats_new') ?? true,
        );
      } catch (_) {}
    });
    return const UpdatePrefs();
  }

  Future<void> set({bool? enabled, bool? automatic, bool? ask, bool? whatsNew}) async {
    state = state.copyWith(enabled: enabled, automatic: automatic, ask: ask, whatsNew: whatsNew);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool('${_k}enabled', state.enabled);
      await p.setBool('${_k}automatic', state.automatic);
      await p.setBool('${_k}ask', state.ask);
      await p.setBool('${_k}whats_new', state.whatsNew);
    } catch (_) {}
  }
}

/// What each version brought, as the till says it after updating. Short and
/// plain: what a clerk notices.
const whatsNewByVersion = <String, List<String>>{
  '1.16.48': ['Split bills: each share shows its own items to the penny, even after someone has paid.'],
  '1.16.49': [
    'Split like Newbridge: move one item between shares with minus and plus.',
    'Equal split shows a card for each person, with their own Bill and Pay now.',
    'Print all the shares\' bills at once, name each share, or split by amount.',
    'After a share is paid, the till asks "Pay the next share?".',
    'Staff drink slips carry a QR code and are easier to redeem.',
  ],
  '1.16.50': ['Your own sale follows you: sign on at another till and bring it over in one tap.'],
  '1.16.51': [
    'Updates: choose automatic, ask first, or off in Settings, and see what is new.',
    'The till repairs itself if a file goes missing, and updates can no longer leave a file out.',
  ],
  '1.16.52': ['X and Z reports always show the float, paid in, paid out, cashback and the cash expected.'],
  '1.16.53': [
    'Tills work together: choose Master or Slave in Settings, Local network. A slave stands in if the master is off.',
    'With the internet down, a till takes the menu, prices and staff from the master, and tables move at once.',
    'End of Day has All tills: one X or Z for the whole venue.',
    'The Z report takes cashback, paid in and cash refunds off the cash expected, as the X always did.',
  ],
  '1.16.54': [
    'Tables now show on every till: a table opened on one till appears on the others.',
    'Each till has its own X and Z. Settings, Local network has a switch to add one report for all tills.',
    'A phone or tablet running Vesopa Go as a Card terminal can take this till\'s card payments (Settings, Card payments).',
  ],
  '1.16.55': [
    'A picked item on the bill is just highlighted: no "1 x selected", no pencil and no item box. Void and Cancel take items off.',
    'Beside the totals: arrows to move down and up the bill, and Select all.',
    'Functions, Discount: money off the highlighted items, or the whole bill when none are highlighted.',
    'After signing in, the till asks which terminal it is, or replaces. Its sales, X and Z carry on under that terminal, and the X and Z show its number and name.',
  ],
  '1.16.56': [
    'A bigger keyboard for every box, along the bottom of the screen like an iPad\'s, with .?123 and #+=. Pull a key down for the small character above it.',
    'The box you are typing in moves up above the keyboard.',
    'Undo, redo, cut, copy, paste and select all above the keys; A- and A+ for the key size; the keyboard button for Dock, Undock, Split or Floating.',
    'Typing on a real keyboard puts the screen keyboard away; the keyboard button in the corner brings it back.',
    'Prices, quantities and covers get a big round number pad.',
  ],
  '1.16.57': [
    'Split bill: items a person has already paid for stay off the split. Open the split again and they are gone from Not split yet, and Left to split is what is still owed.',
    'Card machines: the till now notices when its link to the card machine drops and opens it again by itself, so sales no longer go to a machine the till has lost.',
  ],
  '1.16.58': [
    'Split bill on a table: when one person pays their share, their items leave the table as a sale of their own. The table keeps only what is still owed.',
    'After a share is paid, Leave on table saves the table and clears the till, with no need to press Save Table.',
    'Tables part-paid on the last version are tidied the next time they are paid on.',
  ],
  '1.16.59': [
    'Every text box opens the till\'s keyboard again, including Settings and custom text; number boxes get the number pad.',
    'Gift cards: topping up or paying with one always prints a receipt, with what the card holds now.',
    'Tables in rooms are called by the room: Bar 1, Lounge 1. Table names can repeat in different rooms.',
    'The tills\' tables stay in step: an older copy from the cloud no longer replaces a newer one from the other till.',
    'Settings > Local network > Independent: a till that shares nothing with the others, for venues that need no sharing.',
  ],
  '1.16.63': ['The receipt logo prints as a picture on every printer.'],
  '1.16.64': [
    'Offers on a whole department or group, like a happy hour on drinks, now come off the bill.',
    'A drink rung in happy hour keeps its price if the bill is paid after it ends.',
    'The bill shows Deals as well as Offers, so the lines add up to the total.',
    'Offers keep working when the till starts without the internet.',
  ],
  '1.16.65': ['Vesopa EPOS starts on older Windows 10 tills, Windows 10 IoT 2016 included.'],
  '1.16.66': ['Customer receipts print a QR: scan it for the receipt online, to keep or share.'],
  '1.16.67': [
    'Teya card machines pair with the till by a code: Settings, Card payments, Teya, Pair card machine.',
    'Settings has Dojo and Teya tabs, so each till can take cards on either.',
  ],
  '1.16.68': ['Receipts printed on a Teya card machine use Teya\'s own layout, so they print every time.'],
  '1.16.69': ['A Teya card payment finishes on the till as soon as the card machine approves it.'],
  '1.16.70': ['Teya approvals with a £ in the receipt text reach the till straight away.'],
  '1.16.71': ['Keys on the sale screen answer at once, even with many tables open on other tills and phones.'],
  '1.16.72': [
    'A card refund offers a refund receipt, saying whether it went through, on the receipt printer or the Teya card machine.',
    'Refunds name the card provider that took the payment, Teya or Dojo.',
  ],
  '1.16.73': [
    'A Teya card machine that never picks up a payment (off, flat or offline) is cancelled after 90 seconds, so the till is never stuck.',
    'A cancel the card machine does not confirm within 30 seconds, or a machine that goes silent mid-payment, ends as "not confirmed" and is listed under Failed card payments.',
    'Failed card payments can check a not-confirmed Teya payment with Teya.',
    'Card with cashback is hidden on Teya tills: Teya card machines do not give cashback.',
  ],
  '1.16.74': [
    'A phone running Vesopa Go can be this till\'s card terminal: the back office pairs them (Devices, Vesopa Go devices, Card terminals).',
    'The amount reaches the phone over the venue\'s Wi-Fi first, and through the internet when it cannot.',
    'The card\'s type and last four digits print on the receipt, and a terminal payment is refunded from the till.',
  ],
  '1.16.75': [
    'Staff PINs can be 1 to 8 digits. The till signs on as soon as the PIN is typed, with no Enter key.',
    'Where one PIN starts another (1 and 12), the till waits a moment for the next digit.',
    'A wrong PIN at 8 digits shows a warning and clears, ready to type again.',
  ],
  '1.16.76': [
    'The PIN pad shows one dot for each digit typed, with no empty slots, and says "1 to 8 digits" before you start.',
  ],
  '1.16.77': [
    'Card payments: a third choice beside Dojo and Teya, Vesopa Reader (The Vesopa Kitchen first).',
    'Pair a Vesopa Go phone or tablet with the code on its screen: the customer taps it (Tap to Pay).',
    'Or pair a Vesopa Reader box by tapping a card on it: test payments only, kept as training sales.',
    'If the reader is not reachable, the till says so and offers the card machine once.',
  ],
  '1.16.78': [
    'Vesopa Play: the venue\'s Spotify and Apple Music. Functions > Vesopa Play chooses the music and the speaker.',
    'Connect with Spotify by QR code on play.vesopa.com, so no music password is typed into the till.',
    'Use this till as a speaker: the till plays Spotify through its own speakers or sound system.',
  ],
  '1.16.79': [
    'Vesopa Play: Sign in on this till opens Spotify\'s or Apple\'s own sign-in page.',
    'Drag the song slider to move through a song; volume - and + answer at once.',
  ],
  '1.16.80': [
    'Vesopa Play: Play with no speaker on now picks the venue\'s speaker, or makes this till the speaker by itself.',
  ],
  '1.16.81': [
    'Connect with Spotify signs in with Spotify\'s own page and comes back to the till by itself: no code, no QR.',
    'Connect with Apple Music opens Apple\'s own sign-in.',
    'Play with no speaker on opens the Spotify app on this till, and it plays here.',
  ],
  '1.16.82': [
    'Vesopa Play remembers every speaker the venue has used; asleep ones stay in the list.',
    'The speaker list keeps itself up to date.',
    'A now-playing bar over every screen: drag it anywhere, shrink it to a round bubble, or open every control.',
  ],
  '1.16.84': [
    'Welsh in more places: the side menu, the sale keys, card payments, reasons, allergens and printer choices.',
    'The language is the first thing in Settings: the venue\'s, English or Cymraeg.',
  ],
  '1.16.85': [
    'Vesopa Play: album covers are shown whole, with Spotify beside them.',
  ],
};

/// The notes to show once after an update to [VesopaBrand.appVersion], or
/// null when there is nothing new to say or they were already shown.
Future<List<String>?> whatsNewToShow() async {
  try {
    final p = await SharedPreferences.getInstance();
    final seen = p.getString('vesopa_whats_new_seen');
    final now = VesopaBrand.appVersion;
    if (seen == now) return null;
    await p.setString('vesopa_whats_new_seen', now);
    // A first install has nothing to compare with: no notes.
    if (seen == null) return null;
    return whatsNewByVersion[now];
  } catch (_) {
    return null;
  }
}
