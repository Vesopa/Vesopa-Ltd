import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/api.dart';
import '../data/staff_api.dart';
import '../data/staff_models.dart';
import '../data/vesopa_sso.dart';

final staffApiProvider = Provider<StaffApi>((ref) => StaffApi(ref.watch(apiProvider)));

/// Opens Vesopa's sign-in page and returns an ID token. A seam for tests.
typedef IdTokenSource = Future<String> Function(String issuer, String clientId, {bool selectAccount});

final idTokenSourceProvider = Provider<IdTokenSource>(
  (ref) => (issuer, clientId, {selectAccount = false}) => VesopaSso(issuer: issuer, clientId: clientId).authorize(selectAccount: selectAccount),
);

class StaffSession {
  const StaffSession({this.token, this.me, this.sites = const [], this.pickToken});
  final String? token;
  final StaffMe? me;
  final List<Site> sites;
  final String? pickToken;
  bool get signedIn => token != null && me != null;
  bool get choosingSite => pickToken != null;
}

/// Restaurant mode's session: a 30-day token in the Keychain/Keystore. What
/// the person may do is asked of the server each time the app opens, so a
/// manager who removes someone's role takes effect at once.
class StaffNotifier extends AsyncNotifier<StaffSession> {
  static const _key = 'scrumv_staff_token';

  @override
  Future<StaffSession> build() async {
    final token = await ref.read(secretStoreProvider).read(_key);
    if (token == null) return const StaffSession();
    try {
      final me = await ref.read(staffApiProvider).me(token);
      return StaffSession(token: token, me: me);
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 403) {
        await ref.read(secretStoreProvider).write(_key, null);
        return const StaffSession();
      }
      rethrow;
    }
  }

  Future<void> _finish(SignInResult r) async {
    if (r.needsSite) {
      state = AsyncData(StaffSession(sites: r.sites, pickToken: r.pickToken));
      return;
    }
    await ref.read(secretStoreProvider).write(_key, r.token);
    state = AsyncData(StaffSession(token: r.token, me: r.me));
  }

  /// Throws [SsoFailed] or [ApiException] with words for the person.
  Future<void> signIn({bool selectAccount = false}) async {
    final api = ref.read(staffApiProvider);
    final vesopa = await api.vesopaSignIn();
    if (vesopa == null) throw const ApiException(503, 'Vesopa sign-in is not switched on for Scrum V Express yet.');
    final idToken = await ref.read(idTokenSourceProvider)(vesopa.issuer, vesopa.clientId, selectAccount: selectAccount);
    await _finish(await api.signIn(idToken));
  }

  Future<void> pickSite(int officeId) async {
    final pick = state.value?.pickToken;
    if (pick == null) return;
    await _finish(await ref.read(staffApiProvider).pickSite(pick, officeId));
  }

  Future<void> signOut() async {
    await ref.read(secretStoreProvider).write(_key, null);
    _boToken = null;
    state = const AsyncData(StaffSession());
  }

  /// Called when the server says the session is over (401, or the role was
  /// taken away).
  Future<void> expired() => signOut();

  String? _boToken;
  DateTime? _boUntil;

  /// The back-office session for Stock and Sales, opened once and reused.
  Future<String> backOffice() async {
    final token = (await future).token;
    if (token == null) throw const ApiException(401, 'Please sign in again.');
    if (_boToken != null && _boUntil != null && DateTime.now().isBefore(_boUntil!)) return _boToken!;
    _boToken = await ref.read(staffApiProvider).backOfficeSession(token);
    _boUntil = DateTime.now().add(const Duration(hours: 11));
    return _boToken!;
  }
}

final staffProvider = AsyncNotifierProvider<StaffNotifier, StaffSession>(StaffNotifier.new);
