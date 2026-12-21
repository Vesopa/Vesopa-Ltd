import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/constants.dart';
import 'hardware_fingerprint.dart';
import 'licence_key.dart';
import 'terminal_number.dart';
import 'terminal_relicense.dart' show signedOutKey;
import 'terminal_sync.dart';
import 'terminal_identity.dart';
import 'vesopa_sso.dart';
import '../main.dart' show apiBaseProvider;
import 'package:vesopa_epos/l10n/tr.dart';

/// Who is signed into this terminal.
class Session {
  const Session({
    this.email,
    this.name,
    this.office,
    this.officeName,
    this.token,
    this.terminalToken,
  });

  final String? email;
  final String? name;

  /// The venue whose catalogue and sales this terminal belongs to, as its
  /// **contact email** — the tenancy key every catalogue read and write is
  /// scoped by. It is an identifier, not a name: never show it to a customer.
  final String? office;

  /// The venue's trading name, for anything a customer sees.
  ///
  /// Separate from [office] because that one is an email address, and printing
  /// it at the top of a receipt put a staff address in the customer's hand.
  final String? officeName;

  final String? token;

  /// The terminal's own long-lived credential, issued once at commissioning.
  ///
  /// Separate from [token], which is a *person's* twelve-hour session and is
  /// useless a day later. This one is what lets the till read its venue's staff
  /// list so a PIN can be checked with no network — see StaffRepository.
  ///
  /// Null on a terminal commissioned before v1.3.1.0. Staff sign-on asks such a
  /// till to be signed in again rather than pretending to work.
  final String? terminalToken;

  bool get signedIn => token != null && office != null;

  /// Whether this terminal can pull its staff list. False on a till whose
  /// session predates the terminal token.
  bool get commissioned => terminalToken != null;

  /// What to print above a receipt. Falls back to the product name rather than
  /// to [office]: a till that has not been told its trading name should say
  /// nothing about the venue rather than leak an email address.
  String get venueName =>
      officeName?.trim().isNotEmpty ?? false ? officeName!.trim() : tr('Vesopa');

  /// The same terminal, pointed at another venue.
  ///
  /// Used for one thing: putting a till into its venue's practice copy while a
  /// training account is signed on (`data/demo_session.dart`). Everything that
  /// reads a venue off the session — the catalogue, sync, the kitchen, the
  /// dine-in board — follows without being told, which is the point: a trainee
  /// cannot reach live data because there is no longer a code path to it, not
  /// because every one of those places remembered to check.
  ///
  /// The person's own [token] and identity are kept: it is the same clerk
  /// standing at the same till, practising.
  Session inVenue({
    required String office,
    required String officeName,
    required String terminalToken,
  }) =>
      Session(
        email: email,
        name: name,
        office: office,
        officeName: officeName,
        token: token,
        terminalToken: terminalToken,
      );

  static const empty = Session();

  Map<String, dynamic> toJson() => {
        'email': email,
        'name': name,
        'office': office,
        'officeName': officeName,
        'token': token,
        'terminalToken': terminalToken,
      };

  factory Session.fromJson(Map<String, dynamic> json) => Session(
        email: json['email'] as String?,
        name: json['name'] as String?,
        office: json['office'] as String?,
        officeName: json['officeName'] as String?,
        token: json['token'] as String?,
        terminalToken: json['terminalToken'] as String?,
      );
}

/// One of the sites a login manages, offered when a till is signed in by
/// somebody who runs more than one. See src/sites.js on the server.
class SiteChoice {
  const SiteChoice({required this.id, required this.name, this.home = false});

  final int id;
  final String name;

  /// The login's own site, listed first.
  final bool home;

  factory SiteChoice.fromJson(Map<String, dynamic> j) => SiteChoice(
    id: (j['id'] as num).toInt(),
    name: (j['name'] as String?)?.trim().isNotEmpty ?? false
        ? (j['name'] as String).trim()
        : 'Site ${j['id']}',
    home: j['home'] == true,
  );
}

/// Asks the person signing the till in which site it is for. Returns the
/// chosen site's id, or null if they backed out.
typedef ChooseSite = Future<int?> Function(List<SiteChoice> sites);

class SignInFailed implements Exception {
  SignInFailed(this.message, {this.licenceKey = false});
  final String message;

  /// The server refused this machine over a licence key — it is unknown, it has
  /// been withdrawn, or it belongs to another machine. Carried as a flag rather
  /// than sniffed out of the message, so the sign-in screen can offer the box
  /// to type a key into without matching on wording that may be reworded.
  final bool licenceKey;

  @override
  String toString() => message;
}

/// The terminal's sign-in.
///
/// The till is commissioned by signing in once with a back-office account. That
/// tells it which venue it belongs to — so the office is no longer a build-time
/// flag baked into the APK, and the same binary can be installed in any venue.
///
/// The session is persisted, so the terminal does not demand a password every
/// morning; it is cleared only on an explicit, verified sign-out.
class SessionController extends AsyncNotifier<Session> {
  static const _key = 'session';

  @override
  Future<Session> build() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return Session.empty;
    try {
      return Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return Session.empty;
    }
  }

  /// Sign in against the back office. Only a successful, live response
  /// commissions the terminal — there is no offline path in, because a terminal
  /// that has never spoken to the server has no catalogue to sell from anyway.
  Future<void> signIn({
    required String apiBase,
    required String email,
    required String password,
    ChooseSite? chooseSite,
    int? officeId,
    /// A licence key typed on the sign-in screen, where the venue has one.
    /// Overrides whatever this machine had stored, and is kept when the server
    /// accepts it — so it is typed once per machine and never again.
    String? licenceKey,
  }) async {
    final http.Response res;
    try {
      res = await http
          .post(
            Uri.parse('$apiBase/api/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': email,
              'password': password,
              // Ask for the terminal's own credential as well as this person's
              // session. It is what staff PIN sign-on reads the staff list
              // with, long after the session token below has expired.
              'terminal': true,
              ...await _thisTill(canChoose: chooseSite != null),
              // A key typed just now beats the stored one: this is how a till
              // moved to new hardware, or given a replacement key, gets going.
              if (licenceKey != null && licenceKey.trim().isNotEmpty)
                'licence_key': licenceKey.trim().toUpperCase(),
              'office_id': ?officeId,
            }),
          )
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      throw SignInFailed(
        'Cannot reach the server at $apiBase.\n'
        'Check the address and the network, then try again.',
      );
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;

    if (res.statusCode == 401) {
      throw SignInFailed(tr('That email or password is not correct.'));
    }
    if (res.statusCode != 200) {
      // 409 is the venue's till licences all in use; the server's message
      // names the tills holding them, which is what the manager needs to read.
      // 403 with `licence_key` is a key this machine may not use.
      throw SignInFailed(
        (body['error'] as String?) ?? tr('Sign-in failed.'),
        licenceKey: body['licence_key'] == true,
      );
    }

    // A login that runs more than one site: which one is this till for? Asked,
    // then the same sign-in again with the answer.
    if (body['choose_site'] == true && chooseSite != null) {
      final picked = await chooseSite(_sites(body));
      if (picked == null) throw SignInFailed(tr('Choose a site to sign this till in to.'));
      return signIn(
        apiBase: apiBase,
        email: email,
        password: password,
        chooseSite: chooseSite,
        officeId: picked,
        // Carried through the second attempt, or the till would be refused for
        // the very key that was just typed in.
        licenceKey: licenceKey,
      );
    }

    // The catalogue is keyed by the office's contact email, and the terminal
    // token is what staff PIN sign-on later reads the staff list with. Both are
    // handled in _adopt, which the Vesopa door uses as well.
    // Accepted: remember it, so this till never asks for it again.
    if (licenceKey != null && licenceKey.trim().isNotEmpty) {
      await writeLicenceKey(licenceKey);
    }
    await _adopt(body);
  }

  /// License this till with its venue code, number and access key.
  ///
  /// No person signs in, so nobody is asked to again: the answer is a device
  /// token that lasts until the back office withdraws it, and the key is kept
  /// so a reinstall on this machine only has to be typed once more. It opens
  /// this till and no part of the back office (src/terminal_licences.js).
  Future<void> licenseWithKey({
    required String apiBase,
    required String venueCode,
    required String terminalNumber,
    required String accessKey,
  }) async {
    final key = accessKey.trim().toUpperCase();
    final body = await _commission(apiBase, '/api/terminal/license', {
      ...await _thisTill(canChoose: false),
      'device_kind': 'till',
      'venue_code': venueCode.trim(),
      'terminal_number': terminalNumber.trim(),
      'access_key': key,
      'app_version': VesopaBrand.appVersion,
    });
    await writeLicenceKey(key);
    await _adopt(body);
    // The number it was licensed as is the terminal it is: no need to ask.
    final t = body['terminal'];
    final n = t is Map ? (t['number'] as num?)?.toInt() : int.tryParse(terminalNumber.trim());
    if (n != null) {
      await ref.read(terminalNumberProvider.notifier).adopt(n, t is Map ? t['name'] as String? : null);
    }
    // A till being set up again: its printers and the rest come straight back.
    await restoreTerminalSettings(apiBase: apiBase, version: VesopaBrand.appVersion);
  }

  /// Ask the back office whether a till may be commissioned with a Vesopa
  /// account here.
  ///
  /// Asked rather than compiled in. A till in a venue is updated through a
  /// store release that may be weeks behind the server, so a button baked into
  /// this build would keep offering an option the server had turned off — and
  /// the flag is the whole rollback plan.
  static Future<VesopaOption> option(String apiBase) async {
    try {
      final res = await http
          .get(Uri.parse('$apiBase/api/terminal/vesopa/enabled'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const VesopaOption.off();
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (body['enabled'] != true) return const VesopaOption.off();
      return VesopaOption(
        enabled: true,
        // Absent means false, which is a back office that has not been updated
        // — and that venue keeps the email and password fields it has always
        // had rather than being left with a screen it cannot use.
        only: body['only'] == true,
        issuer: body['issuer'] as String,
        clientId: body['clientId'] as String,
      );
    } catch (_) {
      // A till with no signal cannot be commissioned by any route, so there is
      // nothing to say here beyond hiding a button that would not work.
      return const VesopaOption.off();
    }
  }

  /// Commission this terminal with a Vesopa account.
  ///
  /// The till proves who the person is to `auth.vesopa.com` itself, then hands
  /// the resulting identity token to the back office, which decides what that
  /// is worth and issues the SAME pair of tokens the password form issues. From
  /// [Session] downwards nothing can tell which door was used, which is what
  /// keeps this an addition rather than a second system.
  Future<void> signInWithVesopa({
    required String apiBase,
    required VesopaOption via,
    void Function(Uri url)? onUrl,
    ChooseSite? chooseSite,
  }) async {
    final idToken = await VesopaSso(issuer: via.issuer, clientId: via.clientId)
        .authorize(onUrl: onUrl);

    final till = await _thisTill(canChoose: chooseSite != null);
    var body = await _commission(
      apiBase,
      '/api/terminal/vesopa/commission',
      {'id_token': idToken, ...till},
    );

    // A login that runs more than one site. The Vesopa token is spent by now,
    // so the second half goes with the five-minute pass the server handed back.
    if (body['choose_site'] == true && chooseSite != null) {
      final picked = await chooseSite(_sites(body));
      if (picked == null) throw SignInFailed(tr('Choose a site to sign this till in to.'));
      body = await _commission(
        apiBase,
        '/api/terminal/vesopa/commission/site',
        {'pick_token': body['pick_token'], 'office_id': picked, ...till},
      );
    }

    await _adopt(body);
  }

  Future<Map<String, dynamic>> _commission(
    String apiBase,
    String path,
    Map<String, Object?> payload,
  ) async {
    final http.Response res;
    try {
      res = await http
          .post(
            Uri.parse('$apiBase$path'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw SignInFailed(
        'The till could not reach $apiBase to finish.\n'
        'Check the network and try again.',
      );
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw SignInFailed((body['error'] as String?) ?? tr('The back office refused that sign-in.'));
    }
    return body;
  }

  /// What this till says about itself when it is signed in: which machine it
  /// is (its licence seat is kept against that, so signing the same till in
  /// again does not use a second licence), and whether it can ask which site.
  Future<Map<String, Object?>> _thisTill({required bool canChoose}) async {
    String? name;
    try {
      name = await ref.read(terminalIdentityProvider.future);
    } catch (_) {
      // A till with no name still gets a seat; the back office shows its id.
    }

    // What machine this actually is, as a hash. The device id above is a UUID
    // this install generated, so a copy of the install carries it to a second
    // machine; the fingerprint is read from the hardware every run and cannot
    // be carried. Null off Windows and on anything that will not answer, and
    // null never refuses a sign-in -- see data/hardware_fingerprint.dart.
    String? fingerprint;
    try {
      fingerprint = await HardwareFingerprint.get();
    } catch (_) {
      // A till that cannot identify its hardware still signs in. A licence is
      // not worth being the reason a venue cannot open.
    }

    return {
      'device_id': await terminalDeviceId(),
      'device_name': ?name,
      // Which app is asking, so the server counts this against the venue's till
      // licences and not against the kitchen's.
      'device_kind': 'till',
      'device_fingerprint': ?fingerprint,
      'licence_key': ?await readLicenceKey(),
      if (canChoose) 'site_choice': true,
    };
  }

  static List<SiteChoice> _sites(Map<String, dynamic> body) => [
    for (final s in (body['sites'] as List? ?? const []))
      SiteChoice.fromJson(s as Map<String, dynamic>),
  ];

  /// Take a `/api/login`-shaped response and become that session.
  ///
  /// Shared by both doors on purpose: the office rule and the terminal token
  /// are read in ONE place, so the Vesopa route cannot quietly end up with a
  /// laxer version of either.
  Future<void> _adopt(Map<String, dynamic> body) async {
    final user = body['user'] as Map<String, dynamic>;

    final office = (user['officeEmail'] ?? user['email']) as String?;
    if (office == null) {
      throw SignInFailed(tr('This account is not attached to an office.'));
    }

    final session = Session(
      email: user['email'] as String?,
      name: user['name'] as String?,
      office: office,
      officeName: user['officeName'] as String?,
      token: body['token'] as String?,
      terminalToken: body['terminalToken'] as String?,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(session.toJson()));
    await prefs.remove(signedOutKey);
    state = AsyncData(session);
  }

  /// Clear the session. The caller is responsible for having verified the
  /// password and flushed the outbox first — see AuthService.
  Future<void> signOut() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    await prefs.setBool(signedOutKey, true);
    state = const AsyncData(Session.empty);
  }
}

/// Whether the back office will accept a Vesopa account for commissioning, and
/// what to use if it will.
class VesopaOption {
  const VesopaOption({
    required this.enabled,
    required this.issuer,
    required this.clientId,
    this.only = false,
  });

  const VesopaOption.off()
      : enabled = false,
        only = false,
        issuer = '',
        clientId = '';

  final bool enabled;

  /// Whether this is the ONLY way to commission a terminal.
  ///
  /// The venue's own decision, answered by the back office rather than built
  /// in, so turning it off is a flag and a restart rather than a Store
  /// release — see /api/terminal/vesopa/enabled.
  ///
  /// There is no offline argument for keeping the password form here, and it
  /// is worth saying why: BOTH doors post to the back office. This screen is
  /// shown once, on first run, to commission a terminal against a venue, and a
  /// terminal with no network cannot be commissioned by any route. What a till
  /// does when the broadband drops mid-service is a different question, with a
  /// different answer — it carries on selling from its local database.
  final bool only;

  final String issuer;
  final String clientId;
}

/// What the back office says about signing in with a Vesopa account.
///
/// A provider rather than a call from the page's `initState`, so the two
/// shapes this screen takes — with the password fields and without — can each
/// be built in a test by overriding one thing. That was the practical
/// difference between "the sign-in page is covered" and "somebody will find
/// out at a venue".
///
/// Answers "off" when the back office cannot be reached, which leaves the page
/// exactly as it was before any of this existed.
final vesopaOptionProvider = FutureProvider<VesopaOption>(
  (ref) => SessionController.option(ref.watch(apiBaseProvider)),
);

final sessionControllerProvider =
    AsyncNotifierProvider<SessionController, Session>(SessionController.new);
