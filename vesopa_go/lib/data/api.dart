/// Vesopa Go's calls to the back office.
///
/// A Tap phone is a terminal. It is commissioned like a till and reads the
/// till's own endpoints, mostly at the server's root (`/till/...`): staff,
/// products, the floor and the shared open bills. Screens and modifiers are
/// the exception, mounted under `/api/till/...` (vesopa_server/src/server.js,
/// tillScreenRoutes and tillModifierRoutes), as the till itself reads them. So a table opened on a phone is on
/// every till at once and the other way round. Card payments go through
/// /api/tap/* (vesopa_server/src/tap.js): the venue's Dojo key never comes
/// to the phone.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../config/constants.dart';
import 'go_options.dart';
import 'models.dart';
import 'package:vesopa_go/l10n/tr.dart';

class TapApiError implements Exception {
  const TapApiError(this.status, this.message, [this.body = const {}]);
  final int status;
  final String message;
  final Map<String, dynamic> body;
  @override
  String toString() => message;
}

/// Stripe's own id for a payment, which its tenders keep as their reference.
bool isStripePayment(String? reference) => RegExp(r'^pi_[A-Za-z0-9]{8,}$').hasMatch(reference ?? '');

class TapApi {
  TapApi({this.base = apiBase, http.Client? client}) : _client = client ?? http.Client();

  final String base;
  final http.Client _client;

  /// The terminal token, once commissioned. Only this one is kept: the
  /// back-office session the commission also returns is thrown away, because
  /// a phone leaves the building and must not open the back office.
  String? token;

  /// The venue's contact email: what the till endpoints are scoped by.
  String? office;

  /// Told how each request went (data/connection.dart): its path, the status
  /// (0 for no answer, and why), and how long it took.
  void Function(String path, int status, Duration took, [Object? why])? onEnd;

  Future<Map<String, dynamic>> _send(String method, String path, [Object? body, Duration timeout = const Duration(seconds: 20)]) async {
    final req = http.Request(method, Uri.parse('$base$path'))
      ..headers.addAll({
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      });
    if (body != null) req.body = jsonEncode(body);
    final http.Response res;
    final watch = Stopwatch()..start();
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(timeout));
    } catch (e) {
      onEnd?.call(path, 0, watch.elapsed, e);
      throw TapApiError(0, tr('No connection to Vesopa. Check the wifi or mobile data.'));
    }
    // One given longer than most, or asked to wait for a card machine to move
    // (?wait=), is not a sign of a slow connection.
    onEnd?.call(path, res.statusCode, timeout.inSeconds > 20 || path.contains('?wait=') ? Duration.zero : watch.elapsed);
    Map<String, dynamic> j;
    try {
      final d = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body);
      j = d is Map<String, dynamic> ? d : {'items': d};
    } catch (_) {
      j = {};
    }
    if (res.statusCode >= 400) {
      throw TapApiError(res.statusCode, (j['error'] as String?) ?? tr('Vesopa answered {0}.', [res.statusCode]), j);
    }
    return j;
  }

  /// Any POST, for the outbox.
  Future<Map<String, dynamic>> post(String path, Map<String, Object?> body) => _send('POST', path, body);

  /// GET and PUT for features that use plain till endpoints (Vesopa Play).
  Future<Map<String, dynamic>> getJson(String path) => _send('GET', path);
  Future<Map<String, dynamic>> put(String path, Map<String, Object?> body) => _send('PUT', path, body);

  String get _o => Uri.encodeQueryComponent(office ?? '');

  // ---- Setting the phone up --------------------------------------------------

  /// Continue with Vesopa: an ID token in, a terminal token out (or a site to
  /// choose). The phone takes a till seat: it counts as one of the tills.
  /// Which Vesopa Auth client and issuer this app signs in with: Vesopa Go's
  /// own when the back office has it, else the till's. Vesopa Auth knows apps
  /// by their client id, so this is asked rather than built in.
  Future<({String issuer, String clientId})> signInClient() async {
    for (final path in const ['/api/go/vesopa/enabled', '/api/terminal/vesopa/enabled']) {
      try {
        final j = await _send('GET', path);
        final id = j['clientId'] as String?;
        if (j['enabled'] == true && id != null && id.isNotEmpty) {
          return (issuer: (j['issuer'] as String?) ?? authIssuer, clientId: id);
        }
      } on TapApiError catch (e) {
        if (e.status == 0) rethrow;
      }
    }
    throw TapApiError(503, tr('Continue with Vesopa is not switched on for this back office yet.'));
  }

  Future<Map<String, dynamic>> commission(String idToken, {required String device, required String deviceId}) =>
      _send('POST', '/api/terminal/vesopa/commission', {
        'id_token': idToken,
        // Vesopa Go is its own licence (licences.js: none unless the venue is offered it).
        'device_kind': 'go',
        'device_name': device,
        'device_id': deviceId,
        'site_choice': true,
      });

  /// License this device with its venue code, number and access key.
  Future<Map<String, dynamic>> licenseWithKey({
    required String venueCode,
    required String terminalNumber,
    required String accessKey,
    required String device,
    required String deviceId,
    required String version,
  }) =>
      _send('POST', '/api/terminal/license', {
        'device_kind': 'go',
        'venue_code': venueCode,
        'terminal_number': terminalNumber,
        'access_key': accessKey.trim().toUpperCase(),
        'device_name': device,
        'device_id': deviceId,
        'app_version': version,
      });

  /// Scan and connect: a new screen asks for a code to show.
  Future<Map<String, dynamic>> linkStart({required String device, required String version, bool tv = false}) =>
      _send('POST', '/api/device/link/start', {'device_name': device, 'app_version': version, 'tv': tv});

  /// The new screen asking whether somebody has let it in yet.
  Future<Map<String, dynamic>> linkPoll(String code, String secret) =>
      _send('POST', '/api/device/link/poll', {'code': code, 'secret': secret});

  /// This device, already in the venue, letting a new screen in.
  Future<Map<String, dynamic>> linkApprove(String code, {required String mode, String? name}) =>
      _send('POST', '/api/device/link/approve', {'code': code, 'mode': mode, 'name': ?name});

  // Card terminal mode (vesopa_server src/go_terminal.js).

  /// The terminal: "I am here", answered with the payment waiting for it.
  /// A TV or screen (Kitchen, Customer display): "I am here", for the remote
  /// on a phone or tablet (src/go_remote.js).
  Future<Map<String, dynamic>> screenHello({required String deviceId, required String name, required String mode, bool live = true, bool tv = false, Map<String, Object?>? local}) =>
      _send('POST', '/api/go/screen/hello', {'device_id': deviceId, 'name': name, 'mode': mode, 'live': live, 'tv': tv, 'local': ?local, 'app': goAppVersion});

  /// The keys pressed on this screen after [after], through the back office.
  Future<Map<String, dynamic>> screenKeys(String deviceId, int after) =>
      _send('GET', '/api/go/screen/keys?device_id=${Uri.encodeQueryComponent(deviceId)}&after=$after');

  /// The venue's screens awake now, for the remote.
  Future<Map<String, dynamic>> awakeScreens(String deviceId) =>
      _send('GET', '/api/go/screens?device_id=${Uri.encodeQueryComponent(deviceId)}');

  /// Press a key on a screen: up, down, left, right, ok, back, next, previous, settings, refresh.
  Future<Map<String, dynamic>> screenKey(String deviceId, String key, {String? id, int? index, String? text}) =>
      _send('POST', '/api/go/screens/${Uri.encodeComponent(deviceId)}/key', {'key': key, 'id': ?id, 'index': ?index, 'text': ?text});

  /// What a screen shows now, for the phone's mirror of it.
  Future<Map<String, dynamic>> screenStateOf(String deviceId) =>
      _send('GET', '/api/go/screens/${Uri.encodeComponent(deviceId)}/state');

  /// This screen's state, for the phones controlling it.
  Future<void> screenState(String deviceId, Map<String, Object?> state) async {
    await _send('POST', '/api/go/screen/state', {'device_id': deviceId, 'state': state});
  }

  Future<Map<String, dynamic>> terminalHello({required String deviceId, required String name, String? gateway, bool ready = true, String? why}) =>
      _send('POST', '/api/go/terminal/hello', {'device_id': deviceId, 'name': name, 'gateway': ?gateway, 'ready': ready, 'why': ?why});

  /// The terminal: where a payment has got to, and how it ended.
  Future<Map<String, dynamic>> terminalUpdate(
    String id, {
    required String deviceId,
    required String status,
    String? step,
    String? paymentId,
    String? message,
    String? gateway,
    bool uncertain = false,
    Map<String, Object?>? create,
  }) =>
      _send('POST', '/api/go/terminal/requests/$id/update', {
        // A payment a till sent over the local link: registered here too
        // (create, amount_minor, reference, from, clerk), src/go_terminal.js.
        ...?create,
        'device_id': deviceId,
        'status': status,
        'step': ?step,
        'payment_id': ?paymentId,
        'message': ?message,
        'gateway': ?gateway,
        'uncertain': uncertain,
      });

  /// The till: the venue's card terminals awake now, this device left out.
  Future<Map<String, dynamic>> terminalsAwake(String deviceId) =>
      _send('GET', '/api/go/terminals?device_id=${Uri.encodeQueryComponent(deviceId)}');

  /// The till: send a terminal an amount.
  /// The same [id] sent twice is one payment.
  Future<Map<String, dynamic>> terminalPay({required String deviceId, required int amountMinor, String? reference, required String from, String? clerk, String? id}) =>
      _send('POST', '/api/go/terminal/pay', {'device_id': deviceId, 'amount_minor': amountMinor, 'reference': ?reference, 'from': from, 'clerk': ?clerk, 'id': ?id});

  // ---- Vesopa Reader pairing (vesopa_server/src/till_reader.js, 2026-12-17) --
  // A till (this Go, by its device id) pairs with a Go card terminal by the
  // code that terminal shows. Only where the server allows it.

  /// Switched on here? This till's paired reader, and the readers awake.
  Future<Map<String, dynamic>> tillReader(String tillId) =>
      _send('GET', '/api/till/vesopa-reader?till_id=${Uri.encodeQueryComponent(tillId)}');

  /// Ask [deviceId] (a Go card terminal) to show a pairing code.
  Future<Map<String, dynamic>> tillReaderPair({required String tillId, required String tillName, required String deviceId}) =>
      _send('POST', '/api/till/vesopa-reader/pair', {'till_id': tillId, 'till_name': tillName, 'kind': 'go', 'device_id': deviceId});

  /// The code typed here: 400 wrong, 410 run out.
  Future<Map<String, dynamic>> tillReaderConfirm({required String tillId, required String tillName, required String deviceId, required String code}) =>
      _send('POST', '/api/till/vesopa-reader/pair/confirm', {'till_id': tillId, 'till_name': tillName, 'device_id': deviceId, 'code': code});

  Future<Map<String, dynamic>> tillReaderUnpair(String tillId) => _send('DELETE', '/api/till/vesopa-reader', {'till_id': tillId});

  Future<Map<String, dynamic>> terminalRequest(String id) => _send('GET', '/api/go/terminal/requests/$id');
  /// One whose answer never came back; the server will not take it any more if
  /// it is not there (`known: false`).
  Future<Map<String, dynamic>> terminalLost(String id) => _send('GET', '/api/go/terminal/requests/$id?lost=1');
  Future<Map<String, dynamic>> terminalCancel(String id) => _send('POST', '/api/go/terminal/requests/$id/cancel');

  /// A login that runs several sites picks one with the five-minute pass.
  Future<Map<String, dynamic>> commissionSite(String pickToken, Object officeId, {required String device, required String deviceId}) =>
      _send('POST', '/api/terminal/vesopa/commission/site', {
        'pick_token': pickToken,
        'office_id': officeId,
        // Vesopa Go is its own licence (licences.js: none unless the venue is offered it).
        'device_kind': 'go',
        'device_name': device,
        'device_id': deviceId,
      });

  /// Settings, Switch venue (vesopa_server/src/go_venues.js): a manager's PIN
  /// for the venues on this device's Vesopa account, and a five-minute pass.
  Future<Map<String, dynamic>> venueUnlock(String pin) => _send('POST', '/till/venues/unlock', {'pin': pin});

  /// Move this device to [venue], or to its test venue: a new terminal token.
  /// A test venue is copied the first time, which takes longer than most calls.
  Future<Map<String, dynamic>> venueSwitch({required String pass, required int venue, required bool test, required String device, required String deviceId}) =>
      _send('POST', '/till/venues/switch', {'pass': pass, 'venue': venue, 'test': test, 'device_name': device, 'device_id': deviceId}, const Duration(seconds: 90));

  /// Every Go licence in use: sign [seatId] out with the ten-minute pass that
  /// came with the refusal, and this device takes its seat.
  Future<Map<String, dynamic>> releaseSeatAndCommission(String releaseToken, String seatId, {required String device, required String deviceId}) =>
      _send('POST', '/api/terminal/vesopa/commission/release-seat', {
        'release_token': releaseToken,
        'seat_id': seatId,
        'device_kind': 'go',
        'device_name': device,
        'device_id': deviceId,
        'site_choice': true,
      });

  /// Signing out gives this device's licence back at once (devices.js), as
  /// the till's own Sign out does.
  Future<void> releaseOwnSeat() => _send('POST', '/till/seat/release', const {}).timeout(const Duration(seconds: 4));

  /// A new venue on Vesopa Go alone (vesopa_server/src/tap.js).
  Future<Map<String, dynamic>> registerVenue({
    required String idToken,
    required String venueName,
    required String businessType,
    required String postcode,
    required String device,
    required String deviceId,
    String country = 'GB',
    String? district,
    String? area,
  }) =>
      _send('POST', '/api/tap/register', {
        'id_token': idToken,
        'venue_name': venueName,
        'business_type': businessType,
        'postcode': postcode,
        'country': country,
        'district': ?district,
        'area': ?area,
        'name': device,
        'device_id': deviceId,
      });

  // ---- The venue -----------------------------------------------------------------

  Future<List<Clerk>> staff() async {
    final j = await _send('GET', '/till/staff');
    final list = (j['staff'] ?? j['items'] ?? const []) as List;
    return [for (final s in list) Clerk.fromJson(s as Map<String, dynamic>)];
  }

  Future<List<dynamic>> products() async => (await _send('GET', '/till/products?office=$_o'))['items'] as List? ?? const [];
  Future<Map<String, dynamic>> modifiers() => _send('GET', '/api/till/modifiers?office=$_o');
  Future<List<dynamic>> screens() async => (await _send('GET', '/api/till/screens?office=$_o'))['screens'] as List? ?? const [];
  Future<List<dynamic>> floor() async => (await _send('GET', '/till/floor?office=$_o'))['items'] as List? ?? const [];

  // ---- Shared open bills (vesopa_server/src/terminals.js) --------------------------

  Future<Map<String, dynamic>> openBills({int since = 0}) => _send('GET', '/till/open-bills?since=$since');
  Future<Map<String, dynamic>> saveBill(Map<String, Object?> bill) => _send('POST', '/till/open-bills', bill);
  Future<Map<String, dynamic>> claimBill(String id, String terminal) => _send('POST', '/till/open-bills/$id/claim', {'terminal': terminal});
  Future<void> retireBill(String id, {String reason = 'settled'}) => _send('DELETE', '/till/open-bills/$id?reason=$reason');

  // ---- Members and vouchers (vesopa_server/src/commerce.js, as the till) ----------

  /// A Vesopa Loyalty member by their card or member number (the code the
  /// Loyalty app shows, scanned or typed).
  Future<Member> member(String number) async =>
      Member.fromJson(await _send('GET', '/api/loyalty/card?office=$_o&number=${Uri.encodeQueryComponent(number)}'));

  /// What [code] takes off a bill of [subtotalMinor]; `valid` false says why not.
  Future<Map<String, dynamic>> checkVoucher(String code, int subtotalMinor) =>
      _send('GET', '/api/vouchers/validate?office=$_o&code=${Uri.encodeQueryComponent(code)}&subtotal_minor=$subtotalMinor');

  // ---- Kitchen ------------------------------------------------------------------

  Future<Map<String, dynamic>> kitchenBoard() => _send('GET', '/till/kitchen/board?minutes=90');

  // ---- Card payments on this phone (vesopa_server/src/tap.js) ----------------------

  // ---- Stripe Tap to Pay (vesopa_server/src/stripe.js) --------------------
  // Mounted under /api (server.js: app.use('/api', stripeRoutes(...))), unlike
  // the till's /till routes. Without it every Stripe call was a 404 (2026-11-07);
  // test/api_paths_test.dart pins each one.

  Future<Map<String, dynamic>> stripeConfig() => _send('GET', '/api/till/stripe/config');

  // ---- Signing up: identity, business, bank and licence (go_onboarding.js) ----

  /// Where the venue's sign-up checks stand, and what comes next.
  Future<Map<String, dynamic>> onboardingStatus({bool refresh = false}) =>
      _send('GET', '/api/go/onboarding${refresh ? '?refresh=1' : ''}');

  Future<Map<String, dynamic>> saveBusiness({
    required String type,
    required String legalName,
    required int expectedMonthlyMinor,
    required int averageSaleMinor,
    String? tradeLicence,
  }) =>
      _send('PUT', '/api/go/onboarding/business', {
        'business_type': type,
        'legal_name': legalName,
        'expected_monthly_minor': expectedMonthlyMinor,
        'average_sale_minor': averageSaleMinor,
        'trade_licence': ?tradeLicence,
      });

  /// Bangladesh (2026-12-09): where Vesopa pays the venue's QR takings, a
  /// bKash, Nagad or Rocket wallet or a bank account. Returns the status.
  Future<Map<String, dynamic>> savePayout(Map<String, String> details) => _send('PUT', '/api/go/onboarding/payout', details);

  /// A Stripe Identity session for the owner's ID and selfie, with the
  /// ephemeral key Stripe's mobile sheet needs.
  Future<Map<String, dynamic>> identitySession() => _send('POST', '/api/go/onboarding/identity', {'mobile': true});

  /// The venue's Stripe account (made on the first call) and an account
  /// session for Stripe's own onboarding screens.
  Future<Map<String, dynamic>> stripeOnboardingSession() => _send('POST', '/api/go/onboarding/stripe');

  /// The licence's SetupIntent (the website's card step; the app uses [licenceTrial]).
  Future<Map<String, dynamic>> licenceSession() => _send('POST', '/api/go/onboarding/licence');

  /// The app's licence step (owner, 2026-11-26): the 14-day trial starts with
  /// no card, and nothing is paid in the app (App Store 3.1.1, Google Play's
  /// payments policy). Vesopa emails the owner about the licence; the website
  /// sign-up still takes a card. Returns the sign-up's status.
  Future<Map<String, dynamic>> licenceTrial() => _send('POST', '/api/go/onboarding/licence/trial');

  /// Leave a sign-up step for later (identity, stripe), or come back to it.
  /// The venue stays capped until it is done (go_onboarding.js).
  Future<Map<String, dynamic>> onboardingSkip(String step) => _send('POST', '/api/go/onboarding/skip', {'step': step});
  Future<Map<String, dynamic>> onboardingUnskip(String step) => _send('POST', '/api/go/onboarding/unskip', {'step': step});

  /// A screen's own name before connecting it ("Connect Bar TV?").
  Future<Map<String, dynamic>> linkInfo(String code) => _send('GET', '/api/device/link/${Uri.encodeComponent(code)}');

  /// The owner's manager PIN, once the checks are done: they become the
  /// venue's first manager, and Go's EPOS opens.
  Future<Map<String, dynamic>> setOwnerPin({required String name, required String pin}) =>
      _send('POST', '/api/go/onboarding/owner-pin', {'name': name, 'pin': pin});
  Future<Map<String, dynamic>> stripeConnectionToken() => _send('POST', '/api/till/stripe/connection-token', const {});
  /// [attempt] is new for every try, so a second try on the same bill is a
  /// new payment, not the first one handed back (2026-11-08).
  Future<Map<String, dynamic>> stripePayment(int amountMinor, {String? reference, String? attempt}) =>
      _send('POST', '/api/till/stripe/payments', {'amount_minor': amountMinor, 'reference': ?reference, 'attempt': ?attempt});
  Future<Map<String, dynamic>> stripeCancel(String id) => _send('POST', '/api/till/stripe/payments/$id/cancel', const {});
  Future<Map<String, dynamic>> googlePayCharge(int amountMinor, String token, {String? reference, String? id}) =>
      _send('POST', '/api/till/stripe/google-pay', {'amount_minor': amountMinor, 'token': token, 'reference': ?reference, 'id': ?id});

  /// What became of a reader or Google Pay payment asked for with this
  /// device's own [id]: Stripe's id and the reader (server stripe.js).
  Future<Map<String, dynamic>> stripeAsked(String id) => _send('GET', '/api/till/stripe/asked/$id');
  Future<Map<String, dynamic>> stripePaymentState(String id) => _send('GET', '/api/till/stripe/payments/$id');

  // Stripe card readers, for a device without Tap to Pay (an iPad).
  Future<Map<String, dynamic>> stripeReaders() => _send('GET', '/api/till/stripe/readers');
  Future<Map<String, dynamic>> stripeAddReader({String code = '', String label = '', bool simulated = false}) =>
      _send('POST', '/api/till/stripe/readers', {'registration_code': code, 'label': label, 'simulated': simulated});
  Future<Map<String, dynamic>> stripeRenameReader(String reader, String label) =>
      _send('POST', '/api/till/stripe/readers/${Uri.encodeComponent(reader)}/label', {'label': label});
  Future<Map<String, dynamic>> stripeReaderPayment(String reader, int amountMinor, {String? reference, String? id}) =>
      _send('POST', '/api/till/stripe/reader-payments', {'reader': reader, 'amount_minor': amountMinor, 'reference': ?reference, 'id': ?id});
  Future<Map<String, dynamic>> stripeReaderPaymentState(String id, String reader) =>
      _send('GET', '/api/till/stripe/reader-payments/$id?reader=${Uri.encodeQueryComponent(reader)}');
  Future<Map<String, dynamic>> stripeReaderCancel(String id, String reader) =>
      _send('POST', '/api/till/stripe/reader-payments/$id/cancel', {'reader': reader});
  /// Sandbox only: hand the simulated reader a test card (approved, declined,
  /// insufficient_funds, expired: the Stripe checklist's cases).
  Future<Map<String, dynamic>> stripeReaderPresent(String reader, {String card = 'approved'}) =>
      _send('POST', '/api/till/stripe/readers/$reader/present', {'card': card});

  Future<Map<String, dynamic>> tapConfig() => _send('GET', '/api/tap/config');

  /// This device's own card machine: 'dojo', 'teya' or 'stripe' (Vesopa
  /// Reader), '' for the venue's choice. Saved in the back office (Devices).
  Future<Map<String, dynamic>> setCardProvider(String provider) => _send('PUT', '/api/tap/card-provider', {'provider': provider});

  // ---- A Bangladesh venue's features (server venue_features.js) ---------------

  /// The QR starter set: each feature with its state (on, locked, requested, declined).
  Future<Map<String, dynamic>> features() => _send('GET', '/api/tap/features');

  /// Ask Vesopa for a feature; answers the features again.
  Future<Map<String, dynamic>> requestFeature(String key, {String? note}) =>
      _send('POST', '/api/tap/features/$key/request', {if (note != null && note.isNotEmpty) 'note': note});

  // ---- QR Pay (server qr_pay.js) ---------------------------------------------

  /// A QR payment for one tender; the same [id] again answers the same payment.
  Future<Map<String, dynamic>> qrCreate({
    required String id,
    required int amountMinor,
    String? billRef,
    String? billName,
    String? customerName,
    Bill? bill,
  }) =>
      _send('POST', '/api/tap/qr', {
        'id': id,
        'amount_minor': amountMinor,
        'bill_ref': ?billRef,
        if (billName != null && billName.isNotEmpty) 'bill_name': billName,
        if (customerName != null && customerName.isNotEmpty) 'customer_name': customerName,
        // The lines, so the customer's page and receipt show what it is for.
        if (bill != null) ...{
          'items': [
            for (final l in bill.lines)
              {'name': l.product.name, 'qty': l.quantity, 'total_minor': l.totalMinor, 'notes': [for (final c in l.choices) c.name]},
          ],
          if (bill.discountMinor > 0) 'discount_minor': bill.discountMinor,
          if (bill.serviceMinor > 0) 'service_minor': bill.serviceMinor,
          if (bill.paidMinor > 0) 'paid_before_minor': bill.paidMinor,
          'bill_total_minor': bill.totalMinor,
        },
      });

  Future<Map<String, dynamic>> qrStatus(String id) => _send('GET', '/api/tap/qr/${Uri.encodeComponent(id)}');
  Future<Map<String, dynamic>> qrCancel(String id) => _send('POST', '/api/tap/qr/${Uri.encodeComponent(id)}/cancel', const {});
  Future<void> qrEmail(String id, String email) => _send('POST', '/api/tap/qr/${Uri.encodeComponent(id)}/email', {'email': email});

  /// The till's settings Go follows: consolidate lines, the idle screen.
  Future<Map<String, dynamic>> tillSettings() => _send('GET', '/api/till-settings/public?office=$_o');

  /// Clocks [staffId] in unless their shift is already open (`/till/clock`
  /// toggles, so it is asked first). Answers whether a shift was started.
  Future<bool> clockIn(int staffId) async {
    final open = (await _send('GET', '/till/clock'))['open'] as List? ?? const [];
    if (open.any((o) => (o as Map)['staff_id'] == staffId)) return false;
    await _send('POST', '/till/clock', {'staff_id': staffId, 'terminal': 'Vesopa Go'});
    return true;
  }

  /// Customers by name, phone, email or card, as the till's Customer key.
  /// [show] is the list's filter (CustomerShow.wire); a back office from
  /// before it answers everybody.
  Future<List<dynamic>> customers(String q, {String show = ''}) async {
    // A list, which _send hands back under `items`.
    final r = await _send('GET', '/till/customers?office=$_o${q.trim().isEmpty ? '' : '&q=${Uri.encodeQueryComponent(q.trim())}'}${show.isEmpty ? '' : '&show=$show'}');
    return r['items'] as List? ?? const [];
  }

  /// Emails a customer the link to their card for their phone's wallet
  /// (vesopa_server customer_card_email.js), to the address the venue has.
  Future<void> sendCustomerCard(String id) => _send('POST', '/till/customers/${Uri.encodeComponent(id)}/card', {'office': office});

  /// A customer's last visits and what they usually have (vesopa_server
  /// customer_visits.js); null from a back office without the route.
  Future<Map<String, dynamic>?> customerVisits(String id) async {
    try {
      return await _send('GET', '/till/customers/${Uri.encodeComponent(id)}/visits?office=$_o');
    } on TapApiError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// A new customer, joined to the venue's loyalty scheme as the till does.
  Future<Map<String, dynamic>> createCustomer({required String name, String phone = '', String email = '', bool marketing = false}) =>
      _send('POST', '/till/customers', {
        'office': office,
        'name': name,
        if (phone.isNotEmpty) 'phone': phone,
        if (email.isNotEmpty) 'email': email,
        'marketing_opt_in': marketing,
      });

  /// A customer's name, phone and email (vesopa_server tap.js).
  Future<void> updateCustomer(String id, {required String name, String phone = '', String email = ''}) =>
      _send('PUT', '/api/tap/customers/${Uri.encodeComponent(id)}', {'name': name, 'phone': phone, 'email': email});

  /// Go's own layouts for a kind of device (`tablet` or `phone`).
  Future<Map<String, dynamic>> layouts(String form) => _send('GET', '/api/tap/layouts?form=$form');

  /// The venue's logo corner radius (4 to 9), set by a manager on Go: the
  /// same Go option the back office sets (vesopa_server tap.js). Answers it.
  Future<double> setMarkRadius(double radius, {required int clerkId, required String pin}) async {
    final r = await _send('PUT', '/api/tap/go-options/look', {'mark_radius': radius.round(), 'clerk_id': clerkId, 'pin': pin});
    return GoOptions.markRadiusOf(r['mark_radius']);
  }

  /// A screen as a manager arranged it here; null buttons = back to the till's.
  Future<void> saveLayout(String form, int screenId, List<Map<String, dynamic>>? buttons, {required int clerkId, required String pin}) =>
      _send('PUT', '/api/tap/layouts/$form/$screenId', {'buttons': buttons, 'clerk_id': clerkId, 'pin': pin});

  /// DeepSeek's suggested layout of [screenId] for this kind of device, from
  /// four weeks of sales (vesopa_server layout_ai.js). Not saved: the editor
  /// shows it and a manager saves it or not.
  Future<Map<String, dynamic>> suggestLayout(String form, int screenId, {String goal = ''}) =>
      _send('POST', '/api/tap/layouts/suggest', {'form': form, 'screen_id': screenId, 'goal': goal});

  /// The venue's mix & match deals, as the till reads them.
  Future<List<dynamic>> deals() async => (await _send('GET', '/till/deals?office=$_o'))['items'] as List? ?? const [];

  /// The floor plan as moved on this device (the venue's one floor, as the
  /// till's floor editor saves it).
  Future<void> saveFloor(List<TableInfo> tables) => _send('PUT', '/till/floor/tables', {
        'tables': [
          for (final t in tables)
            if (t.rowId != null)
              {'id': t.rowId, 'pos_x': t.x, 'pos_y': t.y, 'width': t.width, 'height': t.height, 'shape': t.round ? 'circle' : 'rect', 'seats': t.seats, 'colour': t.colour},
        ],
      });

  // ---- Memberships and Events & tickets (the till's own routes) ---------------

  Future<List<dynamic>> membershipPlans() async => (await _send('GET', '/till/memberships/plans'))['items'] as List? ?? const [];

  Future<List<dynamic>> memberships(String q) async =>
      (await _send('GET', '/till/memberships/members${q.trim().isEmpty ? '' : '?q=${Uri.encodeQueryComponent(q.trim())}'}'))['items'] as List? ?? const [];

  Future<Map<String, dynamic>> joinMembership({required int planId, String? customerId, Map<String, String>? newCustomer, int? amountMinor, String? staff}) =>
      _send('POST', '/till/memberships/members', {
        'scheme_id': planId,
        'customer_id': ?customerId,
        'customer': ?newCustomer,
        'amount_minor': ?amountMinor,
        'staff': ?staff,
      });

  /// renew, freeze, unfreeze, cancel or reinstate.
  Future<Map<String, dynamic>> membershipAction(String id, String action, [Map<String, Object?> body = const {}]) =>
      _send('POST', '/till/memberships/members/${Uri.encodeComponent(id)}/$action', body);

  Future<List<dynamic>> events() async => (await _send('GET', '/till/events'))['events'] as List? ?? const [];

  Future<Map<String, dynamic>> sellTickets(int eventId, {required List<Map<String, int>> items, required String name, String? email, String? phone, required int amountMinor, String? staff}) =>
      _send('POST', '/till/events/$eventId/sell', {
        'items': items,
        'name': name,
        if (email != null && email.isNotEmpty) 'email': email,
        if (phone != null && phone.isNotEmpty) 'phone': phone,
        'amount_minor': amountMinor,
        'staff': ?staff,
      });

  Future<Map<String, dynamic>> checkInTicket(String code, {String? staff}) =>
      _send('POST', '/till/events/checkin', {'code': code, 'staff': ?staff});

  /// The venue's photos: `{products: {plu: url}, sections: {name: url}}`.
  Future<Map<String, dynamic>> photos() => _send('GET', '/api/tap/photos');

  /// The venue's modules that are on (memberships, events...), as the till asks.
  Future<Map<String, dynamic>> modules() => _send('GET', '/till/modules');

  /// The venue's reasons for an action (void, cancel, refund, no_sale), as the
  /// back office's Error reasons set them for the tills.
  Future<List<String>> reasons(String action) async =>
      [for (final r in ((await _send('GET', '/till/error-reasons?office=$_o&applies_to=$action'))['items'] as List? ?? const [])) '$r'];

  // ---- Gift cards and deposits, through the till's routes (commerce.js) ----------

  Future<Map<String, dynamic>> giftCard(String code) =>
      _send('GET', '/api/gift-cards/lookup?office=$_o&code=${Uri.encodeQueryComponent(code)}');

  /// Takes [amountMinor] off the card; answers what was taken.
  Future<int> redeemGiftCard(String code, {required int amountMinor, String? orderId, String? clerk}) async {
    final r = await _send('POST', '/api/gift-cards/redeem', {
      'office': office,
      'code': code,
      'amount_minor': amountMinor,
      'order_id': ?orderId,
      'clerk_name': ?clerk,
    });
    return (r['applied_minor'] as num?)?.toInt() ?? (r['redeemed_minor'] as num?)?.toInt() ?? amountMinor;
  }

  /// Spends a member's points (fractional, so it can clear an exact price),
  /// as the till's points route does; answers the balance left.
  Future<double> redeemPoints(String customerId, {required double points, required int valueMinor, String? orderId}) async {
    final r = await _send('POST', '/api/loyalty/points', {
      'office': office,
      'customer_id': customerId,
      'kind': 'redeem',
      'points': double.parse(points.toStringAsFixed(5)),
      'value_minor': valueMinor,
      'order_id': ?orderId,
    });
    final b = r['points_balance'];
    return b is num ? b.toDouble() : double.tryParse('${b ?? ''}') ?? 0;
  }

  /// Gives a member the points for a paid sale (one earn per sale: the server
  /// answers 409 `already_earned` for a second); answers the new balance.
  Future<double> earnPoints(String customerId, {required int points, required int spendMinor, required String orderId}) async {
    final r = await _send('POST', '/api/loyalty/points', {
      'office': office, 'customer_id': customerId, 'kind': 'earn', 'points': points, 'spend_minor': spendMinor, 'order_id': orderId,
    });
    final b = r['points_balance'];
    return b is num ? b.toDouble() : double.tryParse('${b ?? ''}') ?? 0;
  }

  Future<Map<String, dynamic>> deposit(String reference) =>
      _send('GET', '/api/deposits/lookup?office=$_o&reference=${Uri.encodeQueryComponent(reference)}');

  /// Uses [amountMinor] of a deposit; answers what was applied.
  Future<int> redeemDeposit(String reference, {required int amountMinor, String? orderId}) async {
    final r = await _send('POST', '/api/deposits/redeem', {
      'office': office,
      'reference': reference,
      'amount_minor': amountMinor,
      'order_id': ?orderId,
    });
    return (r['applied_minor'] as num?)?.toInt() ?? amountMinor;
  }

  /// This device's screen and kind, for the back office's device list;
  /// answers the screen saver picture chosen for this device, if any.
  Future<String?> reportDevice(Map<String, Object?> device) async =>
      (await _send('POST', '/api/tap/device', device))['idle_image_url'] as String?;

  /// Today across the venue: every till and device (vesopa_server tap.js).
  Future<Map<String, dynamic>> today() => _send('GET', '/api/tap/today');

  /// The venue over any period, with the period before it to compare
  /// (vesopa_server tap_overview.js). [period] is a key of the catalogue's
  /// `ranges`; [from] and [to] (yyyy-mm-dd) go with `custom`.
  Future<Map<String, dynamic>> reportOverview({
    required String period,
    String? from,
    String? to,
    String? terminal,
    required int clerkId,
    required String pin,
  }) =>
      _send('POST', '/api/tap/reports/overview', {
        'period': period,
        'from': ?from,
        'to': ?to,
        'terminal': ?terminal,
        'clerk_id': clerkId,
        'pin': pin,
      });

  /// A sale's receipt as the back office's own PDF (tap_counter.js), the same
  /// one the Windows till draws; [reprint] marks it as a copy, for printing.
  Future<Uint8List> receiptPdf(String id, {bool reprint = false}) async {
    final http.Response res;
    try {
      res = await _client.get(
        Uri.parse('$base/api/tap/receipts/${Uri.encodeComponent(id)}/pdf${reprint ? '?reprint=1' : ''}'),
        headers: {'Accept': 'application/pdf', if (token != null) 'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 12));
    } catch (_) {
      throw TapApiError(0, tr('No connection to Vesopa. Check the wifi or mobile data.'));
    }
    final pdf = res.bodyBytes.length > 4 && String.fromCharCodes(res.bodyBytes.take(4)) == '%PDF';
    if (res.statusCode != 200 || !pdf) throw TapApiError(res.statusCode == 200 ? 502 : res.statusCode, tr('Vesopa answered {0}.', [res.statusCode]));
    return res.bodyBytes;
  }

  /// The drawer today: what should be in it and every movement
  /// (tap_counter.js). [terminal] is one device's name; null for every till.
  Future<Map<String, dynamic>> drawer({String? terminal, required int clerkId, required String pin}) =>
      _send('POST', '/api/tap/drawer', {'terminal': ?terminal, 'clerk_id': clerkId, 'pin': pin});

  /// The venue's own screen, for the Windows tills and every Go device. The
  /// server checks the manager, and drops this [form]'s own layout of it.
  Future<Map<String, dynamic>> saveVenueScreen(int screenId, List<Map<String, dynamic>> buttons, {required String form, required int clerkId, required String pin}) =>
      _send('PUT', '/api/tap/screens/$screenId/buttons', {'buttons': buttons, 'form': form, 'clerk_id': clerkId, 'pin': pin});

  /// Every back-office report (owner, 2026-11-26: "Vesopa Go should be
  /// capable to do everything"): what can be run, and over what.
  Future<Map<String, dynamic>> reportCatalogue() => _send('GET', '/api/tap/reports/catalogue');

  /// One report, run by a member of staff whose PIN the server checks.
  Future<Map<String, dynamic>> runReport({
    required String report,
    required String period,
    String? from,
    String? to,
    String? terminal,
    required int clerkId,
    required String pin,
  }) =>
      _send('POST', '/api/tap/reports/run', {
        'report': report,
        'period': period,
        'from': ?from,
        'to': ?to,
        'terminal': ?terminal,
        'clerk_id': clerkId,
        'pin': pin,
      });

  /// The venue's banknote keys and their pictures (back office, as the till's).
  Future<List<dynamic>> cashNotes() async => (await _send('GET', '/till/denominations?office=$_o'))['items'] as List? ?? const [];

  /// A photo taken or chosen on the device, as a data URI; answers its address.
  Future<String> uploadPhoto(String dataUri) async => (await _send('POST', '/api/tap/uploads', {'data': dataUri}))['url'] as String;

  /// A product's price (pounds) and photo, as the till's own product edit.
  Future<void> updateProduct(int plu, {double? price, String? imageUrl}) =>
      _send('PATCH', '/till/products/$plu', {'price': ?price, 'image_url': ?imageUrl});

  /// The online menu shows the product's new photo too.
  Future<void> menuPhoto(int plu, String imageUrl) => _send('PUT', '/api/tap/menu-photo/$plu', {'image_url': imageUrl});

  /// Staff photos, `{photos: {id: url}}`.
  Future<Map<String, dynamic>> staffPhotos() => _send('GET', '/api/tap/staff-photos');

  /// The venue's receipt branding, as the tills print it.
  Future<Map<String, dynamic>> branding() => _send('GET', '/api/branding/public?office=$_o');

  /// A Tap to Pay terminal secret for Dojo's SDK (six hours).
  /// What went wrong on the phone (Dojo's SDK, Apple's reader), for the back
  /// office's Card payments page. Best effort: never fails the payment flow.
  Future<void> reportTapError(String paymentId, {required String where, required String code, String? message}) async {
    try {
      await _send('POST', '/api/tap/payments/$paymentId/client-error', {'where': where, 'code': code, 'message': message ?? ''});
    } catch (_) {}
  }

  /// Tells the server a Tap to Pay set-up step (activate, link) failed before
  /// any payment existed, so it shows in the server's log for the venue.
  Future<void> reportTapSetupError({required String step, required String env, required String code, String? message}) async {
    try {
      await _send('POST', '/api/tap/client-error', {'where': step, 'env': env, 'code': code, 'message': message ?? ''});
    } catch (_) {}
  }

  /// What Dojo's Tap to Pay on Pocket SDK needs (/api/tap/pocket-config):
  /// the venue's Dojo API key and partner ids. Kept in memory only.

  /// A Tap to Pay problem on this device, for the server's log (2026-11-04):
  /// what Dojo's SDK said, and the phone it said it on. Never card data.
  Future<void> reportTap(Map<String, Object?> what) async {
    try {
      await _send('POST', '/api/tap/client-log', what);
    } catch (_) {}
  }

  /// A Tap to Pay secret and the Dojo environment it belongs to: `production`
  /// when the venue's key is live, else `staging` (Dojo's sandbox).
  Future<({String secret, String env, String? location})> tapSecret(String platform) async {
    final r = await _send('POST', '/api/tap/secret', {'platform': platform});
    // The server says which environment Dojo's SDK needs for this secret
    // (sdk_env: a sandbox account's secret from api.dojo.tech is production's).
    final sdk = r['sdk_env'] as String?;
    return (
      secret: r['secret'] as String,
      env: sdk ?? (r['environment'] == 'live' ? 'production' : 'staging'),
      location: (r['location_id'] as String?)?.trim().isEmpty ?? true ? null : (r['location_id'] as String).trim(),
    );
  }

  /// [via] `tap` (this phone) or `machine` (the venue's Dojo card machine).
  Future<Map<String, dynamic>> createPayment({
    required String id,
    required int amountMinor,
    int tipMinor = 0,
    String? billRef,
    String? clerk,
    String via = 'tap',
    String? terminalId,
  }) =>
      _send('POST', '/api/tap/payments', {
        'id': id,
        'amount_minor': amountMinor,
        'tip_minor': tipMinor,
        'bill_ref': billRef,
        'clerk': clerk,
        'via': via,
        // This device's own card machine (Card machine page); else the venue's.
        'terminal_id': ?terminalId,
      });

  // ---- Vesopa Reader (ESP32 + PN532; vesopa_server/src/vesopa_reader.js) ----

  /// A reader set up over Bluetooth: its own token for the Vesopa server.
  Future<String> pairReader({required String readerId, required String name, required String deviceId}) async {
    final j = await _send('POST', '/api/go/readers/pair', {'reader_id': readerId, 'name': name, 'device_id': deviceId});
    final t = j['token'];
    if (t is! String || t.isEmpty) throw TapApiError(500, tr('Vesopa did not pair the reader. Try again.'));
    return t;
  }

  /// The venue's readers the Vesopa server has heard from.
  Future<List<Map<String, dynamic>>> readers() async =>
      [for (final r in ((await _send('GET', '/api/go/readers'))['readers'] as List? ?? const [])) if (r is Map) Map<String, dynamic>.from(r)];

  /// Update a reader's firmware over the Wi-Fi (vesopa_server/src/reader_firmware.js); its update back.
  Future<Object?> updateReader(String readerId) async =>
      (await _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/update'))['update'];
  Future<Object?> readerAutoUpdate(String readerId, bool on) async =>
      (await _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/auto-update', {'on': on}))['update'];

  /// A job for a reader through the Vesopa server: `pay` (a TEST payment) or `read`.
  Future<Map<String, dynamic>> readerJob(String readerId, {required String id, required String kind, int amountMinor = 0, String? purpose, String? prompt}) =>
      _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs', {
        'id': id, 'kind': kind, if (kind == 'pay') 'amount_minor': amountMinor, 'currency': 'GBP',
        'purpose': ?purpose, 'prompt': ?prompt,
      });

  /// Clocks in or out the member of staff an identify job named (the server's state decides which).
  Future<Map<String, dynamic>> readerClock(String readerId, String jobId) =>
      _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs/${Uri.encodeComponent(jobId)}/clock', {'terminal': 'Vesopa Go'});

  /// A manager's approval by the card an identify job read: the server checks
  /// their keys and logs it (403 when they may not).
  Future<Map<String, dynamic>> readerApprove(String readerId, String jobId, {required String action, String? askedBy, String? detail}) =>
      _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs/${Uri.encodeComponent(jobId)}/approve',
          {'action': action, 'asked_by': ?askedBy, 'detail': ?detail});

  /// An approval by PIN, for the same log as the card ones.
  Future<void> auditApproval({required String action, String? askedBy, required String approvedBy, int? approvedById, String? detail}) =>
      _send('POST', '/api/go/audit', {'action': action, 'asked_by': ?askedBy, 'approved_by': approvedBy, 'approved_by_id': ?approvedById, 'detail': ?detail, 'via': 'pin'});

  /// The cards and tags linked to a member (or staff): type, status, ref; never the card's id.
  Future<List<Map<String, dynamic>>> holderCards(String holderId, {String holderKind = 'member'}) async {
    final r = await _send('GET', '/api/go/credentials?holder_kind=$holderKind&holder_id=${Uri.encodeQueryComponent(holderId)}');
    return [for (final c in r['credentials'] as List? ?? const []) if (c is Map) Map<String, dynamic>.from(c)];
  }

  /// Links the card an identify job read to a member (epos_customers.id) or a
  /// member of staff. 409 when someone else has it: ask, then [move].
  Future<Map<String, dynamic>> linkReaderCard(String readerId, String jobId, {required String holderId, String holderKind = 'member', bool move = false}) =>
      _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs/${Uri.encodeComponent(jobId)}/link',
          {'holder_kind': holderKind, 'holder_id': holderId, 'move': move});
  Future<Map<String, dynamic>> readerJobStatus(String readerId, String id) =>
      _send('GET', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs/${Uri.encodeComponent(id)}');
  Future<Map<String, dynamic>> cancelReaderJob(String readerId, String id) =>
      _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs/${Uri.encodeComponent(id)}/cancel');

  /// An approved test payment taken on the Wi-Fi, run again in Stripe's
  /// sandbox by the server (vesopa_server/src/reader_stripe_test.js). Only
  /// the scheme and last four go; never a card number.
  Future<Map<String, dynamic>> readerStripeTest(String readerId, {required String jobId, required int amountMinor, Map<String, Object?> card = const {}}) =>
      _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/stripe-test',
          {'job_id': jobId, 'amount_minor': amountMinor, 'currency': 'GBP', 'card': card});

  /// Refunds a job's Stripe sandbox payment.
  Future<Map<String, dynamic>> refundReaderJob(String readerId, String id) =>
      _send('POST', '/api/go/readers/${Uri.encodeComponent(readerId)}/jobs/${Uri.encodeComponent(id)}/refund');

  /// The venue's free Dojo card machines, and its default.
  Future<Map<String, dynamic>> terminals() => _send('GET', '/api/tap/terminals');

  Future<Map<String, dynamic>> payment(String id) => _send('GET', '/api/tap/payments/$id');
  Future<Map<String, dynamic>> cancelPayment(String id) => _send('POST', '/api/tap/payments/$id/cancel');

  /// What the back office set this device to run as (vesopa_server
  /// go_modes.js): `ask`, `epos`, `kitchen` or `display`, and whether fixed.
  Future<Map<String, dynamic>> goMode() => _send('GET', '/api/go/mode');

  /// A short-lived link to all this venue's online printers.
  Future<Map<String, dynamic>> printProfileLink() => _send('GET', '/api/device/print-profile-link');

  /// A manager changing what this device runs as, after their PIN on it.
  Future<Map<String, dynamic>> changeGoMode(String deviceId, String mode) =>
      _send('POST', '/api/go/mode/change', {'device_id': deviceId, 'mode': mode});

  /// A kitchen or display credential for this device's venue.
  Future<Map<String, dynamic>> goModeToken(String mode, {String? deviceName}) =>
      _send('POST', '/api/go/mode-token', {'mode': mode, 'device_name': ?deviceName});

  /// What this device is showing now, for the back office's Devices page.
  Future<void> reportGoMode(String running) => _send('POST', '/api/go/mode/report', {'running': running});

  /// A card machine payment, asked so the machine's "check the signature"
  /// comes back as `signature` for the clerk to answer (Dojo TS-05/TS-08).
  Future<Map<String, dynamic>> machinePayment(String id) => _send('GET', '/api/tap/payments/$id?signature=ask');
  Future<void> answerSignature(String id, {required bool accepted, String? by}) =>
      _send('POST', '/api/tap/payments/$id/signature', {'accepted': accepted, 'by': ?by});

  /// A refund on the venue's card machine: linked to [paymentId] when given
  /// (what is left of that sale), else any amount. The customer presents the card.
  Future<Map<String, dynamic>> startMachineRefund({
    required String id,
    required int amountMinor,
    required String approvedBy,
    required String reason,
    String? paymentId,
    String? billRef,
    String? terminalId,
    bool offBill = false,
  }) =>
      _send('POST', '/api/tap/machine-refunds', {
        'id': id,
        'amount_minor': amountMinor,
        'approved_by': approvedBy,
        'reason': reason,
        'payment_id': ?paymentId,
        'bill_ref': ?billRef,
        'terminal_id': ?terminalId,
        if (offBill) 'off_bill': true,
      });
  Future<Map<String, dynamic>> machineRefund(String id) => _send('GET', '/api/tap/machine-refunds/$id');
  Future<void> answerRefundSignature(String id, {required bool accepted}) =>
      _send('POST', '/api/tap/machine-refunds/$id/signature', {'accepted': accepted});
  Future<Map<String, dynamic>> cancelMachineRefund(String id) => _send('POST', '/api/tap/machine-refunds/$id/cancel');
  /// A Teya payment taken through Teya's SDK on this device goes back through
  /// that SDK (set by the session while it is in use, 2026-12-17).
  static Future<Map<String, dynamic>> Function(String gatewayPaymentId, int amountMinor)? teyaSdkRefund;

  /// [attempt] names this refund (what had gone back before it, and how much):
  /// asked again after a lost answer, Stripe then gives the money back once.
  Future<Map<String, dynamic>> refund(String id, {int? amountMinor, required String approvedBy, required String reason, String attempt = ''}) async {
    // A Stripe payment goes back through Stripe. It used to be sent to Dojo's
    // route, which has never heard of it (2026-12-24).
    if (isStripePayment(id)) {
      final r = await _send('POST', '/api/till/stripe/refunds', {
        'payment_intent': id,
        'amount_minor': ?amountMinor,
        'reference': attempt.isEmpty ? '$id-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}' : '$id-$attempt',
        'approved_by': approvedBy,
        'reason': reason,
      });
      if (const {'failed', 'canceled'}.contains(r['status'])) throw TapApiError(409, tr('Stripe could not send the refund.'), r);
      return r;
    }
    final viaSdk = teyaSdkRefund;
    if (id.startsWith('teya:') && viaSdk != null) {
      if (amountMinor == null || amountMinor <= 0) throw TapApiError(400, tr('Type the amount to refund.'));
      return viaSdk(id.substring(5), amountMinor);
    }
    // A Teya payment goes back to its card through Teya, as on the till.
    if (id.startsWith('teya:')) {
      final r = await _send('POST', '/api/till/teya/refunds', {
        'gateway_payment_id': id.substring(5),
        'amount_minor': ?amountMinor,
        'reference': 'vesopa-refund-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
      });
      if (r['ok'] != true) throw TapApiError(409, '${r['message'] ?? 'Teya refused the refund.'}', r);
      return r;
    }
    return _send('POST', '/api/tap/payments/$id/refund', {
      'amount_minor': ?amountMinor,
      'approved_by': approvedBy,
      'reason': reason,
    });
  }

  /// All of a payment back to its card, off a bill that is still open: the
  /// back office then does not take it for a refund of the sale the bill
  /// becomes. Asked again after a lost answer, the money goes back once.
  Future<Map<String, dynamic>> giveBack(String id, {required int amountMinor, required String approvedBy, required String reason}) =>
      isStripePayment(id) || id.startsWith('teya:')
          ? refund(id, amountMinor: amountMinor, approvedBy: approvedBy, reason: reason, attempt: '0-$amountMinor')
          : _send('POST', '/api/tap/payments/$id/refund', {'amount_minor': amountMinor, 'approved_by': approvedBy, 'reason': reason, 'off_bill': true});

  /// Money a gift card paid towards a bill, back on the card.
  Future<Map<String, dynamic>> giftCardBack(String orderId, {required int amountMinor, required String clerk, required String reason}) =>
      _send('POST', '/api/gift-cards/reverse', {'office': office, 'order_id': orderId, 'amount_minor': amountMinor, 'clerk_name': clerk, 'note': reason});

  // ---- Teya card machines (the till's own routes, vesopa_server src/teya.js) ----

  /// Whether the venue takes cards with Teya, and its machines. A server
  /// without Teya answers 404: Teya is off.
  Future<Map<String, dynamic>> teyaConfig() async {
    try {
      return await _send('GET', '/api/till/teya/config');
    } on TapApiError catch (e) {
      if (e.status == 404) return const {'enabled': false};
      rethrow;
    }
  }

  /// Send a payment to a Teya machine; answers Teya's payment request id.
  Future<String> teyaPay({required String terminalId, required int amountMinor, required String reference, String? orderId, required String tillName}) async {
    final r = await _send('POST', '/api/till/teya/payments', {
      'terminal_id': terminalId,
      'amount_minor': amountMinor,
      'type': 'SALE',
      'reference': reference,
      'idempotency_key': reference,
      'order_id': ?orderId,
      'till_name': tillName,
    });
    final id = '${r['id'] ?? ''}';
    if (id.isEmpty) throw TapApiError(502, tr('Teya did not accept the payment.'));
    return id;
  }

  /// Where a Teya payment is, waiting up to [wait] seconds for it to move.
  Future<Map<String, dynamic>> teyaStatus(String id, {int wait = 15}) =>
      _send('GET', '/api/till/teya/payments/${Uri.encodeComponent(id)}?wait=$wait');

  /// Teya's id for a payment asked for with [reference] whose answer was lost.
  Future<Map<String, dynamic>> teyaAsked(String reference) => _send('GET', '/api/till/teya/asked/${Uri.encodeComponent(reference)}');

  Future<void> teyaCancel(String id) => _send('POST', '/api/till/teya/payments/${Uri.encodeComponent(id)}/cancel');

  /// Settings, Licences, This device: the venue's Vesopa Go licence
  /// (vesopa_server go_modes.js GET /api/go/licence).
  Future<Map<String, dynamic>> goLicence() => _send('GET', '/api/go/licence');

  /// The venue's language, English or Welsh (vesopa_server/src/venue_language.js).
  Future<Map<String, dynamic>> tapLanguage() => _send('GET', '/api/tap/language');

  /// The Google Wallet Smart Tap reader key (vesopa_server/src/go_smart_tap.js):
  /// {enabled, collectorId, keyVersion, key (base64 PKCS#8)}.
  Future<Map<String, dynamic>> smartTapConfig() => _send('GET', '/api/go/smart-tap');

  /// Tell the back office which machine Teya's SDK on this device is paired
  /// with (Card Payments, Teya, card machines), or that it has none.
  Future<void> teyaSdkLink({required String state, Map<String, Object?>? pairing, String? note, String? sdkVersion}) =>
      _send('PUT', '/api/till/teya/sdk-link', {
        'state': state,
        ...?pairing,
        'note': ?note,
        'sdk_version': ?sdkVersion,
      });

  // ---- Receipts (the till's own history, vesopa_server src/server.js) ---------

  static String _ymd(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  /// Every till's sales between two dates, newest first, with what has gone
  /// back. An older back office sends 200 at most, whatever [limit] says.
  Future<List<dynamic>> receipts({required DateTime from, required DateTime to, int limit = 200}) async =>
      (await _send('GET', '/till/receipts?office=$_o&from=${_ymd(from)}&to=${_ymd(to)}&limit=$limit'))['items'] as List? ?? const [];

  /// One receipt: its lines, how it was paid and every refund against it.
  Future<Map<String, dynamic>> receipt(String id) => _send('GET', '/till/receipts/${Uri.encodeComponent(id)}?office=$_o');

  Future<void> emailReceipt(String orderId, String email) => _send('POST', '/api/tap/receipts', {'order_id': orderId, 'email': email});

  // ---- Notifications (vesopa_server/src/bo_push.js) ---------------------------

  /// This phone's Firebase Cloud Messaging token, under the venue it is signed
  /// in to: the same messages the back office sends by Web Push (a sale, a
  /// refund, a till gone offline, a new order, the day's takings). Which of
  /// them follows [mode], what the device runs as (left out: not known yet), and
  /// [prefs], its own switches by kind (go_notify.dart). Safe to send again.
  Future<Map<String, dynamic>> pushDevice(String fcmToken, String platform, {String? version, String? device, String? mode, Map<String, bool>? prefs}) =>
      _send('POST', '/api/push/device', {
        'token': fcmToken,
        'platform': platform,
        'app': 'go',
        'app_version': ?version,
        'device_id': ?device,
        'mode': ?mode,
        'prefs': ?prefs,
      });

  /// No more notifications to this phone (signing out of the venue).
  Future<void> pushDeviceRemove(String fcmToken) => _send('POST', '/api/push/device/remove', {'token': fcmToken});

  /// The live boxes (vesopa_server/src/go_live.js, go_live.dart): this phone may
  /// have them. [start] holds ActivityKit's push-to-start tokens by kind,
  /// 'orders' and 'cast'. [boxes] says what stands on the Lock Screen now: a
  /// box's own token, or null for none of that kind.
  Future<void> pushLive(String fcmToken, String platform, {Map<String, String>? start, Map<String, String?>? boxes}) =>
      _send('POST', '/api/push/live', {'token': fcmToken, 'platform': platform, 'start': ?start, 'boxes': ?boxes});

  /// A running box's own token, or null when the person swiped it away: [was]
  /// is then the token it had, so that no other box is taken for it.
  Future<void> pushLiveActivity(String fcmToken, String kind, String? update, {String? was}) =>
      _send('POST', '/api/push/live/activity', {'token': fcmToken, 'kind': kind, 'update': update, 'was': ?was});
}
