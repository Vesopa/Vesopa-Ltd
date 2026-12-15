/// The pretend Vesopa Reader: what the ESP32 + PN532 keeps and does, on an
/// Android phone. vesopa_go/vesopa_reader/README.md is the protocol; this
/// follows firmware 0.9.0 (vesopa_reader.ino) message for message, so Vesopa
/// Go pairs with it from Cards › Vesopa Reader Connect and sends it jobs as it
/// would the board:
///
///   * Bluetooth set-up (ble_setup.dart): INFO, CONFIG, NETWORKS, encrypted
///   * the venue's Wi-Fi (lan_server.dart): port 8787, Bonjour `_vesopago._tcp`
///   * the Vesopa server (cloud_link.dart): the live link, else HTTPS polling
///
/// A job ("tap a card", a test payment, "who is this?") is answered from the
/// screen: a real NFC tap on this phone, a pretend tap or swipe of one of The
/// Vesopa Kitchen's cards, or a pretend bank card. Payments are TESTS, as on
/// the real reader: no money moves.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cards.dart';

/// The firmware this sim speaks. Go checks versions (0.5.0 for encrypted
/// set-up, 0.7.0 for identify), so it says the real one it copies.
const simFirmware = '0.9.0';
const localPort = 8787;
const defaultServer = 'https://go.vesopaepos.com';
const jobLimit = Duration(seconds: 60);

enum JobState { idle, waiting, done }

/// How the card reached the sim, for the history.
enum ReadVia { nfc, tap, swipe, bank, button }

class ReaderJob {
  ReaderJob({required this.id, required this.kind, required this.amountMinor, required this.currency, required this.fromCloud, this.purpose = '', String prompt = ''})
      : started = DateTime.now(),
        prompt = kind == 'pay' ? 'Tap a card or phone' : (kind == 'identify' && prompt.isNotEmpty ? prompt : 'Tap a card');

  final String id;

  /// pay, read or identify
  final String kind;
  final int amountMinor;
  final String currency;
  final bool fromCloud;

  /// identify only: member, loyalty, staff, enrol or any
  final String purpose;
  String prompt;
  final DateTime started;
  JobState state = JobState.waiting;
  Map<String, dynamic>? result;
  bool reported = false;

  String get title => switch (kind) {
        'pay' => 'Test payment of ${money(amountMinor, currency)}',
        'identify' => 'Who is this? (${purpose.isEmpty ? 'any' : purpose})',
        _ => 'Read a card',
      };
}

/// One line of the history: what Go asked, what was sent, what came back.
class SimEvent {
  SimEvent(this.text, {this.detail, this.ok = true}) : at = DateTime.now();
  final String text;
  final String? detail;
  final bool ok;
  final DateTime at;
}

class SimReader extends ChangeNotifier {
  SimReader._();
  static final instance = SimReader._();

  static const _secure = FlutterSecureStorage();

  // ---- What it keeps (the firmware's Preferences) ----------------------------
  String readerId = '';
  String readerName = 'Vesopa Reader';
  String ssid = '';
  String server = defaultServer;
  String cloudToken = '';
  String localKey = '';

  /// none, connecting, online, failed
  String wifiState = 'none';
  String? ip;

  /// The NFC board: a phone without NFC still "has" one, pretend taps answer.
  bool nfcBoard = true;
  bool phoneNfc = false;

  /// Live state, shown on the screen.
  bool bleAdvertising = false;
  String? bleError;
  int bleClients = 0;
  bool lanUp = false;
  String? lanError;
  bool cloudOk = false;
  bool liveLink = false;
  String? cloudError;

  /// The always-on role the back office set (till waits for Go's jobs).
  String role = 'till';

  ReaderJob? job;
  final events = <SimEvent>[];
  final _logQueue = <String>[];

  bool get paired => localKey.isNotEmpty;
  bool get venue => cloudToken.isNotEmpty;
  String get shortId => readerId.length >= 4 ? readerId.substring(readerId.length - 4) : readerId;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    readerId = p.getString('sim_id') ?? '';
    if (readerId.isEmpty) {
      final r = Random.secure();
      readerId = 'VR-SIM${List.generate(2, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join().toUpperCase()}';
      await p.setString('sim_id', readerId);
    }
    readerName = p.getString('sim_name') ?? 'Vesopa Reader Sim $shortId';
    ssid = p.getString('sim_ssid') ?? '';
    server = p.getString('sim_server') ?? defaultServer;
    cloudToken = await _secure.read(key: 'sim_token') ?? '';
    localKey = await _secure.read(key: 'sim_lkey') ?? '';
    if (ssid.isNotEmpty) wifiState = 'online';
    ip = await localIp();
    log('Vesopa Reader Sim $readerId, firmware $simFirmware (sim), ${paired ? 'paired to a Vesopa Go device' : 'not paired yet'}');
    notifyListeners();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('sim_name', readerName);
    await p.setString('sim_ssid', ssid);
    await p.setString('sim_server', server);
    await _secure.write(key: 'sim_token', value: cloudToken);
    await _secure.write(key: 'sim_lkey', value: localKey);
  }

  /// Hold BOOT for 5 seconds: forget the Wi-Fi and the pairing.
  Future<void> forget() async {
    ssid = '';
    cloudToken = '';
    localKey = '';
    wifiState = 'none';
    server = defaultServer;
    readerName = 'Vesopa Reader Sim $shortId';
    job = null;
    await save();
    log('forgot the Wi-Fi and the pairing (as holding BOOT for 5 s)');
    pairingChanged.add(null);
    notifyListeners();
  }

  /// Told when the pairing or token changes, so the links start or stop.
  final pairingChanged = StreamController<void>.broadcast();

  // ---- The log (the back office's live view) ---------------------------------

  void log(String line) {
    debugPrint('[reader] $line');
    _logQueue.add(line);
    if (_logQueue.length > 100) _logQueue.removeAt(0);
  }

  List<String> takeLogs([int max = 20]) {
    final n = min(max, _logQueue.length);
    final out = _logQueue.sublist(0, n);
    _logQueue.removeRange(0, n);
    return out;
  }

  void note(String text, {String? detail, bool ok = true}) {
    events.insert(0, SimEvent(text, detail: detail, ok: ok));
    if (events.length > 200) events.removeLast();
    notifyListeners();
  }

  // ---- INFO (the Bluetooth status) -------------------------------------------

  /// The firmware's infoJson(), with [pk] and [sec] from this connection.
  Map<String, Object?> info({String? pk, bool sec = false}) => {
        'id': readerId,
        'name': readerName,
        'fw': simFirmware,
        'wifi': wifiState,
        'ssid': ssid,
        if (wifiState == 'online' && ip != null) 'ip': ip,
        'port': localPort,
        'paired': paired,
        'venue': venue,
        'pn532': nfcBoard,
        'cloud': cloudOk,
        'pk': ?pk,
        'sec': sec,
      };

  /// Told when INFO changed, so Bluetooth notifies it.
  final infoChanged = StreamController<void>.broadcast();
  void touchInfo() {
    infoChanged.add(null);
    notifyListeners();
  }

  // ---- Set-up messages (already opened and checked by ble_setup.dart) --------

  /// `wifi`: a phone is already on a network, so it "joins" at once and
  /// reports this phone's own address. Go then pairs.
  Future<void> joinWifi(String newSsid) async {
    ssid = newSsid;
    wifiState = 'connecting';
    touchInfo();
    log('joining Wi-Fi $newSsid (the sim uses this phone\'s own connection)');
    ip = await localIp();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    wifiState = 'online';
    await save();
    log(ip == null ? 'on the network, but no Wi-Fi address: Go will use the Vesopa server' : 'on the Wi-Fi at $ip');
    note('Wi-Fi set by Go', detail: '$newSsid · ${ip ?? 'no address'}');
    touchInfo();
  }

  /// `pair`: the Vesopa server's token for this reader, and the pairing key.
  Future<void> pair({required String token, required String lkey, String? name, String? newServer}) async {
    cloudToken = token;
    localKey = lkey;
    if (name != null && name.isNotEmpty) readerName = name.length > 40 ? name.substring(0, 40) : name;
    if (newServer != null && newServer.startsWith('https://')) server = newServer;
    await save();
    log('paired to a Vesopa Go device: $readerName');
    note('Paired with Vesopa Go', detail: '$readerName · $server');
    pairingChanged.add(null);
    touchInfo();
  }

  // ---- Jobs ------------------------------------------------------------------

  /// Takes a job from Go (Wi-Fi) or the server. False when busy with another.
  bool startJob(ReaderJob j) {
    final current = job;
    if (current != null && current.state == JobState.waiting && current.id != j.id) return false;
    if (current != null && current.id == j.id) return true;
    job = j;
    log(switch (j.kind) {
      'pay' => 'test payment of ${money(j.amountMinor, j.currency)} started (${j.fromCloud ? 'through Vesopa' : 'on the Wi-Fi'}): waiting for a tap',
      'identify' => 'identify (${j.purpose}) started (${j.fromCloud ? 'through Vesopa' : 'on the Wi-Fi'}): waiting for a tap',
      _ => 'card read started (${j.fromCloud ? 'through Vesopa' : 'on the Wi-Fi'}): waiting for a tap',
    });
    note('Go asks: ${j.title}', detail: j.fromCloud ? 'through the Vesopa server' : 'on the Wi-Fi');
    _jobTimer?.cancel();
    _jobTimer = Timer(jobLimit, () {
      if (job?.id == j.id && j.state == JobState.waiting) _finish({'status': 'timeout', 'message': 'No card was tapped.'}, 'Timed out', ok: false);
    });
    jobStarted.add(j);
    notifyListeners();
    return true;
  }

  Timer? _jobTimer;
  final jobStarted = StreamController<ReaderJob>.broadcast();
  final jobFinished = StreamController<ReaderJob>.broadcast();

  void cancelJob(String id) {
    final j = job;
    if (j == null || j.id != id || j.state != JobState.waiting) return;
    log('job cancelled by Vesopa Go');
    _finish({'status': 'cancelled', 'message': 'Cancelled'}, 'Go cancelled it', ok: false);
  }

  bool get waiting => job?.state == JobState.waiting;

  void _finish(Map<String, dynamic> result, String text, {String? detail, bool ok = true}) {
    final j = job;
    if (j == null || j.state != JobState.waiting) return;
    _jobTimer?.cancel();
    j.result = {...result, 'test': true};
    j.state = JobState.done;
    j.prompt = '';
    note(text, detail: detail, ok: ok);
    jobFinished.add(j);
    notifyListeners();
  }

  /// A member, gift or staff card, by a pretend tap or swipe.
  /// Null when it went to Go; else why not.
  String? present(TestCard card, ReadVia via) {
    final j = job;
    final how = via == ReadVia.swipe ? 'Swiped' : 'Tapped';
    if (j == null || j.state != JobState.waiting) {
      if (role != 'till' && venue) {
        queueTap(credential: {'type': 'uid', 'value': card.uid, 'tech': 'ntag215'}, label: '$how ${card.subtitle}');
        return null;
      }
      return 'Go has not asked for a card. Open a card sheet in Go first (Cards › Check a member\'s card, a staff sign-in, a gift card...).';
    }
    if (j.kind == 'pay') return 'Go asked for a payment: pick a bank card below.';
    if (j.kind == 'identify') {
      log('identify tap: ntag215 (7-byte id)');
      _finish({'status': 'read', 'credential': {'type': 'uid', 'value': card.uid, 'tech': 'ntag215'}},
          '$how ${card.subtitle}', detail: 'Sent as tag id ${card.uid}. The Vesopa server says who it is.');
      return null;
    }
    // A read job: the card's number, as a tag's id. Go's card sheet takes it as the number.
    final number = card.number.toUpperCase();
    if (j.fromCloud && !card.numberPassesServer) {
      // The server passes on only tag-shaped ids (4, 7 or 10 bytes hex). Sent as the steady id.
      _finish({'status': 'read', 'card': {'scheme': 'tag', 'uid': card.uid}},
          '$how ${card.subtitle}', detail: 'Through the Vesopa server only a tag id goes (${card.uid}). For the card number itself, '
              'put this phone on the same Wi-Fi as Go, or show the QR.', ok: false);
      return null;
    }
    log('card read: tag');
    _finish({'status': 'read', 'card': {'scheme': 'tag', 'uid': number}}, '$how ${card.subtitle}', detail: 'Sent card number $number');
    return null;
  }

  /// A pretend bank card for a TEST payment.
  String? payWith(BankCard c) {
    final j = job;
    if (j == null || j.state != JobState.waiting) return 'Go has not asked for a payment. Start one in Go (Card, or the Vesopa Reader Training key).';
    if (j.kind != 'pay') return 'Go asked for a ${j.kind == 'identify' ? 'member or staff card' : 'card read'}, not a payment.';
    log('${c.scheme} card read: ${c.declines ? 'declined (test)' : 'approved (test)'}');
    _finish({'status': c.declines ? 'declined' : 'approved', 'message': c.declines ? 'Declined (test)' : 'Approved (test)', 'card': c.json},
        '${c.declines ? 'Declined' : 'Approved'}: ${c.title}', detail: '${money(j.amountMinor, j.currency)} test payment, no money moves', ok: !c.declines);
    return null;
  }

  /// A real NFC tap on this phone: [uid] upper-case hex, [phone] when it is a
  /// phone or watch (4-byte random id starting 08), [tech] as the firmware names it.
  String? realTap(String uid, {required bool phone, required String tech}) {
    final j = job;
    if (j == null || j.state != JobState.waiting) {
      if (role != 'till' && venue) {
        queueTap(credential: {'type': phone ? 'phone' : 'uid', 'value': uid, 'tech': phone ? 'phone' : tech}, label: 'NFC tap $uid');
        return null;
      }
      return 'Tag $uid read, but Go has not asked for a card.';
    }
    if (j.kind == 'identify') {
      _finish({'status': 'read', 'credential': {'type': phone ? 'phone' : 'uid', 'value': uid, 'tech': phone ? 'phone' : tech}},
          'NFC tap: $tech $uid', detail: phone ? 'A phone gives a new id every tap: it names nobody.' : 'The Vesopa server says who it is.', ok: !phone);
      return null;
    }
    if (j.kind == 'pay') {
      // A phone cannot read a bank card's payment app as the PN532 does; the tap counts as a test card.
      _finish({'status': 'approved', 'message': 'Approved (test)', 'card': {'scheme': 'other', 'label': phone ? 'Phone (NFC)' : 'NFC card (sim)', if (phone) 'wallet': true}},
          'Approved: NFC tap ($tech)', detail: '${money(j.amountMinor, j.currency)} test payment, no money moves');
      return null;
    }
    _finish({'status': 'read', 'card': {'scheme': 'tag', 'uid': uid, if (phone) 'phone': true}}, 'NFC tap: $tech $uid',
        detail: phone ? 'A phone\'s id is new every tap: Go keeps waiting for a real card.' : 'Sent as the card number', ok: !phone);
    return null;
  }

  /// The tester answers without a card: cancelled, timed out, or an error.
  void answer(String status, String message) => _finish({'status': status, 'message': message}, message, ok: false);

  // ---- Always-on taps (a reader whose back-office role is not "till") --------

  final tapQueue = <Map<String, Object?>>[];
  final tapLabels = <String, String>{};
  void queueTap({required Map<String, Object?> credential, required String label}) {
    final id = DateTime.now().millisecondsSinceEpoch.toRadixString(16).padLeft(8, '0');
    final short = id.substring(id.length - 8);
    tapQueue.add({'t': 'tap', 'id': short, 'credential': credential, 'ts': DateTime.now().millisecondsSinceEpoch ~/ 1000});
    tapLabels[short] = label;
    note('$label (${role.replaceAll('_', ' ')} tap)', detail: 'Sent to the Vesopa server; waiting for its answer');
  }

  void tapAnswered(String id, String outcome, String? message) {
    tapQueue.removeWhere((t) => t['id'] == id);
    final label = tapLabels.remove(id) ?? 'Tap';
    note('$label: $outcome', detail: message, ok: outcome == 'ok');
  }

  /// This phone's address on the venue's network: a private IPv4 on Wi-Fi first.
  static Future<String?> localIp() async {
    try {
      final all = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      String? any;
      for (final i in all) {
        for (final a in i.addresses) {
          final private = a.address.startsWith('192.168.') || a.address.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(a.address);
          if (!private) continue;
          if (i.name.startsWith('wlan')) return a.address;
          any ??= a.address;
        }
      }
      return any;
    } catch (_) {
      return null;
    }
  }

  String jobJson() {
    final j = job;
    return jsonEncode({
      'id': j?.id ?? '',
      'state': j == null ? 'idle' : (j.state == JobState.waiting ? 'waiting' : j.state == JobState.done ? 'done' : 'idle'),
      if (j != null && j.prompt.isNotEmpty) 'prompt': j.prompt,
      if (j != null && j.state == JobState.done && j.result != null) 'result': j.result,
    });
  }
}
