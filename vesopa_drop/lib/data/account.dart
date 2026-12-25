import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import 'drop_api.dart';
import 'local.dart';
import 'orders.dart';

String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

/// A Vesopa Drop account (owner, 2026-12-24: "One Drop account"): one sign-in
/// that works at every restaurant (vesopa_server/src/drop_accounts.js).
class DropAccount {
  const DropAccount({required this.email, this.name, this.phone});

  factory DropAccount.fromJson(Map<String, dynamic> j) =>
      DropAccount(email: _str(j['email']) ?? '', name: _str(j['name']), phone: _str(j['phone']));

  final String email;
  final String? name;
  final String? phone;

  DropAccount copyWith({String? name, String? phone}) => DropAccount(email: email, name: name ?? this.name, phone: phone ?? this.phone);
}

class SavedAddress {
  const SavedAddress({required this.id, this.label, required this.address});

  factory SavedAddress.fromJson(Map<String, dynamic> j) =>
      SavedAddress(id: _int(j['id']), label: _str(j['label']), address: Address.fromJson(j));

  final int id;
  final String? label;
  final Address address;

  String get oneLine => [address.line1, ?address.line2, ?address.town, address.postcode].join(', ');
}

/// An order on the account, from any phone, at any restaurant.
class AccountOrder {
  const AccountOrder({
    required this.publicId,
    required this.status,
    required this.totalPence,
    required this.placedAt,
    required this.restaurant,
    this.slug,
  });

  factory AccountOrder.fromJson(Map<String, dynamic> j) => AccountOrder(
    publicId: _str(j['public_id']) ?? '',
    status: _str(j['status']) ?? 'placed',
    totalPence: _int(j['total_minor']),
    placedAt: (j['placed_at'] is String ? DateTime.tryParse(j['placed_at'] as String)?.toLocal() : null) ?? DateTime.now(),
    restaurant: _str(j['venue_name']) ?? 'Restaurant',
    slug: _str(j['venue_slug']),
  );

  final String publicId;
  final String status;
  final int totalPence;
  final DateTime placedAt;
  final String restaurant;
  final String? slug;
}

/// What the email-code step answered: where the code went, and the handle to check it against.
class CodeSent {
  const CodeSent({required this.challenge, required this.masked});

  final String challenge;
  final String masked;
}

class AccountApi {
  AccountApi(this.api);

  final ApiClient api;

  Future<CodeSent> sendCode(String email) async {
    final j = await api.post('/api/public/drop/otp/send', body: {'email': email.trim()});
    return CodeSent(challenge: _str(j['challenge']) ?? '', masked: _str(j['masked']) ?? email.trim());
  }

  Future<({String token, DropAccount account, bool isNew})> verify(String challenge, String code) async {
    final j = await api.post('/api/public/drop/otp/verify', body: {'challenge': challenge, 'code': code});
    return (
      token: _str(j['token']) ?? '',
      account: DropAccount.fromJson(j['account'] is Map<String, dynamic> ? j['account'] as Map<String, dynamic> : const {}),
      isNew: j['is_new'] == true,
    );
  }

  Future<DropAccount> me(String token) async {
    final j = await api.get('/api/public/drop/me', token: token);
    return DropAccount.fromJson(j['account'] is Map<String, dynamic> ? j['account'] as Map<String, dynamic> : const {});
  }

  Future<DropAccount> update(String token, {required String name, required String phone}) async {
    final j = await api.post('/api/public/drop/me', token: token, body: {'name': name, 'phone': phone});
    return DropAccount.fromJson(j['account'] is Map<String, dynamic> ? j['account'] as Map<String, dynamic> : const {});
  }

  Future<void> signOutEverywhere(String token) => api.post('/api/public/drop/signout', token: token);

  Future<void> delete(String token) => api.post('/api/public/drop/delete', token: token);

  Future<List<SavedAddress>> addresses(String token) async {
    final j = await api.get('/api/public/drop/addresses', token: token);
    final list = j['addresses'] is List ? j['addresses'] as List : const [];
    return [
      for (final a in list)
        if (a is Map<String, dynamic>) SavedAddress.fromJson(a),
    ];
  }

  Future<void> addAddress(String token, Address a, {String? label}) => api.post(
    '/api/public/drop/addresses',
    token: token,
    body: {...a.toJson(), 'instructions': ?a.instructions, if (label != null && label.trim().isNotEmpty) 'label': label.trim()},
  );

  Future<void> deleteAddress(String token, int id) => api.delete('/api/public/drop/addresses/$id', token: token);

  Future<void> linkOrder(String token, String publicId) =>
      api.post('/api/public/drop/orders/link', token: token, body: {'order': publicId});

  Future<List<AccountOrder>> orders(String token) async {
    final j = await api.get('/api/public/drop/orders', token: token);
    final list = j['orders'] is List ? j['orders'] as List : const [];
    return [
      for (final o in list)
        if (o is Map<String, dynamic>) AccountOrder.fromJson(o),
    ];
  }
}

final accountApiProvider = Provider<AccountApi>((ref) => AccountApi(ref.watch(apiClientProvider)));

/// Signed in or not. The token is kept on this phone only; the account details
/// come from the server each time the app starts.
class Session {
  const Session({this.token, this.account});

  final String? token;
  final DropAccount? account;

  bool get signedIn => token != null && account != null;
}

class SessionNotifier extends AsyncNotifier<Session> {
  static const _key = 'drop_token';

  @override
  Future<Session> build() async {
    String? token;
    try {
      token = (await SharedPreferences.getInstance()).getString(_key);
    } catch (_) {}
    if (token == null || token.isEmpty) return const Session();
    try {
      return Session(token: token, account: await ref.read(accountApiProvider).me(token));
    } on ApiException catch (e) {
      // Signed out elsewhere, or the account was deleted: a guest again.
      if (e.unauthorised) {
        await _store(null);
        return const Session();
      }
      // Offline: still signed in; the details load next time.
      return Session(
        token: token,
        account: const DropAccount(email: ''),
      );
    }
  }

  Future<void> _store(String? token) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (token == null) {
        await p.remove(_key);
      } else {
        await p.setString(_key, token);
      }
    } catch (_) {}
  }

  /// Checks the code; returns whether the account is new.
  Future<bool> signIn(String challenge, String code) async {
    final r = await ref.read(accountApiProvider).verify(challenge, code);
    await _store(r.token);
    state = AsyncData(Session(token: r.token, account: r.account));
    // Orders already placed from this phone join the account where the server allows it (recent ones).
    final mine = ref.read(myOrdersProvider).value ?? const [];
    final cutoff = DateTime.now().subtract(const Duration(hours: 2));
    for (final o in mine.where((o) => o.placedAt.isAfter(cutoff))) {
      try {
        await ref.read(accountApiProvider).linkOrder(r.token, o.publicId);
      } catch (_) {}
    }
    // The address book and order list follow the session by themselves.
    return r.isNew;
  }

  Future<void> save({required String name, required String phone}) async {
    final s = state.value;
    if (s == null || !s.signedIn) return;
    final a = await ref.read(accountApiProvider).update(s.token!, name: name, phone: phone);
    state = AsyncData(Session(token: s.token, account: a));
  }

  /// This phone only.
  Future<void> signOut() async {
    await _store(null);
    state = const AsyncData(Session());
  }

  Future<void> signOutEverywhere() async {
    final t = state.value?.token;
    if (t != null) await ref.read(accountApiProvider).signOutEverywhere(t);
    await signOut();
  }

  Future<void> deleteAccount() async {
    final t = state.value?.token;
    if (t != null) await ref.read(accountApiProvider).delete(t);
    await signOut();
    // The name, phone number and address kept for the next checkout go too.
    await ref.read(detailsProvider.notifier).forget();
  }

  /// After an order: put it on the account. Never stops or delays the order.
  /// True when it was linked (the caller refreshes the order list).
  Future<bool> linkOrder(String publicId) async {
    final t = state.value?.token;
    if (t == null) return false;
    try {
      await ref.read(accountApiProvider).linkOrder(t, publicId);
      return true;
    } catch (_) {
      return false;
    }
  }
}

final sessionProvider = AsyncNotifierProvider<SessionNotifier, Session>(SessionNotifier.new);

final savedAddressesProvider = FutureProvider<List<SavedAddress>>((ref) async {
  final s = await ref.watch(sessionProvider.future);
  if (!s.signedIn) return const [];
  return ref.read(accountApiProvider).addresses(s.token!);
}, retry: (_, _) => null);

final accountOrdersProvider = FutureProvider<List<AccountOrder>>((ref) async {
  final s = await ref.watch(sessionProvider.future);
  if (!s.signedIn) return const [];
  return ref.read(accountApiProvider).orders(s.token!);
}, retry: (_, _) => null);
