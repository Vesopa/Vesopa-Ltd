import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/providers.dart';
import '../data/customer_api.dart';
import '../data/models.dart';

final customerApiProvider = Provider<CustomerApi>(
  (ref) => CustomerApi(ref.watch(apiProvider), ref.watch(configProvider).slug),
);

final menuProvider = FutureProvider<Menu>((ref) => ref.watch(customerApiProvider).menu());

final deliveryInfoProvider = FutureProvider<DeliveryInfo>((ref) => ref.watch(customerApiProvider).delivery());

/// The customer's account: a token in the Keychain/Keystore, or signed out.
class AccountState {
  const AccountState({this.token, this.account});
  final String? token;
  final Account? account;
  bool get signedIn => token != null && token!.isNotEmpty;
}

class AccountNotifier extends AsyncNotifier<AccountState> {
  static const _key = 'scrumv_diner_token';
  static const _emailKey = 'scrumv_diner_email';

  @override
  Future<AccountState> build() async {
    final store = ref.read(secretStoreProvider);
    final token = await store.read(_key);
    final email = await store.read(_emailKey);
    return AccountState(token: token, account: token == null ? null : Account(email: email));
  }

  Future<void> _save(String token, Account a) async {
    final store = ref.read(secretStoreProvider);
    await store.write(_key, token);
    await store.write(_emailKey, a.email);
    state = AsyncData(AccountState(token: token, account: a));
  }

  Future<void> signIn(String email, String password) async {
    final r = await ref.read(customerApiProvider).signIn(email: email.trim(), password: password);
    await _save(r.token, r.account);
  }

  Future<void> register({required String email, required String password, String? name, String? phone}) async {
    final r = await ref.read(customerApiProvider).register(email: email.trim(), password: password, name: name, phone: phone);
    await _save(r.token, r.account);
  }

  Future<void> signOut() async {
    final store = ref.read(secretStoreProvider);
    await store.write(_key, null);
    await store.write(_emailKey, null);
    state = const AsyncData(AccountState());
  }

  Future<void> deleteAccount(String password) async {
    final token = state.value?.token;
    if (token == null) return;
    await ref.read(customerApiProvider).deleteAccount(token, password);
    await signOut();
    // Deleted means deleted on this phone too: the name, number and order
    // list kept for the next checkout go with the account.
    await ContactMemory.forget();
  }
}

final accountProvider = AsyncNotifierProvider<AccountNotifier, AccountState>(AccountNotifier.new);

/// Name and phone remembered on this phone for the next order (not secret,
/// and never sent anywhere but the café's own order).
class ContactMemory {
  static const _name = 'scrumv_contact_name';
  static const _phone = 'scrumv_contact_phone';
  static const _recent = 'scrumv_recent_orders';

  static Future<({String name, String phone})> read() async {
    final p = await SharedPreferences.getInstance();
    return (name: p.getString(_name) ?? '', phone: p.getString(_phone) ?? '');
  }

  static Future<void> write(String name, String phone) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_name, name);
    await p.setString(_phone, phone);
  }

  /// Orders placed on this phone, newest first, so a guest can find theirs.
  static Future<List<String>> recentOrders() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(_recent) ?? const [];
  }

  static Future<void> forget() async {
    final p = await SharedPreferences.getInstance();
    for (final k in [_name, _phone, _recent]) {
      await p.remove(k);
    }
  }

  static Future<void> rememberOrder(String publicId) async {
    final p = await SharedPreferences.getInstance();
    final list = [publicId, ...(p.getStringList(_recent) ?? const <String>[]).where((x) => x != publicId)];
    await p.setStringList(_recent, list.take(20).toList());
  }
}
