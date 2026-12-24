import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/providers.dart';
import '../../core/api.dart';
import '../data/dish_photos.dart';
import '../data/models.dart';
import '../data/more_api.dart';
import 'basket.dart';
import 'customer_state.dart';

/// Which customer tab is showing: Home, Menu, Orders, Rewards, Account.
class TabNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void go(int i) => state = i;
}

final customerTabProvider = NotifierProvider<TabNotifier, int>(TabNotifier.new);

/// What the Menu tab searches for, so Home's search box can hand over.
class SearchNotifier extends Notifier<String> {
  @override
  String build() => '';
  void set(String q) => state = q;
}

final menuSearchProvider = NotifierProvider<SearchNotifier, String>(SearchNotifier.new);

/// The section the Menu tab should jump to, when Home's categories ask.
class JumpNotifier extends Notifier<int?> {
  @override
  int? build() => null;
  void to(int? sectionId) => state = sectionId;
}

final menuJumpProvider = NotifierProvider<JumpNotifier, int?>(JumpNotifier.new);

// ---------------------------------------------------------------------------
// Favourites and what this phone has ordered before (kept on the phone only)
// ---------------------------------------------------------------------------

class FavouritesNotifier extends Notifier<Set<int>> {
  static const _key = 'scrumv_favourites';

  @override
  Set<int> build() {
    _load();
    return const {};
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final saved = (p.getStringList(_key) ?? const []).map(int.tryParse).whereType<int>().toSet();
    if (saved.isNotEmpty) state = {...state, ...saved};
  }

  Future<void> toggle(int itemId) async {
    final next = {...state};
    if (!next.remove(itemId)) next.add(itemId);
    state = next;
    HapticFeedback.selectionClick();
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, next.map((e) => '$e').toList());
  }
}

final favouritesProvider = NotifierProvider<FavouritesNotifier, Set<int>>(FavouritesNotifier.new);

/// Dishes ordered on this phone, newest first, with how often.
class RecentDishesNotifier extends Notifier<List<({int id, int times})>> {
  static const _key = 'scrumv_recent_dishes';

  @override
  List<({int id, int times})> build() {
    _load();
    return const [];
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return;
    try {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      state = [for (final m in list) (id: m['id'] as int, times: m['n'] as int)];
    } catch (_) {}
  }

  Future<void> record(Iterable<int> itemIds) async {
    final counts = {for (final r in state) r.id: r.times};
    final order = [...itemIds.toSet(), ...state.map((r) => r.id).where((id) => !itemIds.contains(id))];
    for (final id in itemIds.toSet()) {
      counts[id] = (counts[id] ?? 0) + 1;
    }
    state = [for (final id in order.take(30)) (id: id, times: counts[id] ?? 1)];
    final p = await SharedPreferences.getInstance();
    await p.setString(
      _key,
      jsonEncode([
        for (final r in state) {'id': r.id, 'n': r.times},
      ]),
    );
  }
}

final recentDishesProvider = NotifierProvider<RecentDishesNotifier, List<({int id, int times})>>(RecentDishesNotifier.new);

/// The part of the day, for greetings and suggestions.
enum DayPart { morning, lunch, evening }

DayPart dayPartOf(DateTime t) {
  final m = t.hour * 60 + t.minute;
  if (m < 11 * 60 + 30) return DayPart.morning;
  if (m < 17 * 60) return DayPart.lunch;
  return DayPart.evening;
}

/// The clock, so tests can fix the time of day.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// "Picked for you": dishes suited to the time of day from the café's own
/// sections, the kind of thing this phone orders, and favourites, best
/// first. Only dishes that can be ordered now. Every reason is a real one.
class Pick {
  const Pick(this.item, this.reason);
  final MenuItem item;
  final String reason;
}

List<Pick> recommend(Menu menu, {required DateTime now, required List<({int id, int times})> recent, required Set<int> favourites}) {
  final part = dayPartOf(now);
  final wantSection = part == DayPart.morning ? 'breakfast' : 'lunch';
  final picks = <int, Pick>{};
  final recentIds = recent.map((r) => r.id).toSet();
  final recentSections = <int>{};
  for (final s in menu.sections) {
    if (s.items.any((i) => recentIds.contains(i.id))) recentSections.add(s.id);
  }
  bool good(MenuItem i) => i.canOrder && !recentIds.contains(i.id);
  for (final s in menu.sections) {
    if (!s.name.toLowerCase().contains(wantSection)) continue;
    final items = s.items.where(good).toList()..sort((a, b) => (photoFor(b) != null ? 1 : 0).compareTo(photoFor(a) != null ? 1 : 0));
    for (final i in items.take(6)) {
      picks[i.id] = Pick(i, part == DayPart.morning ? 'Breakfast is on' : 'Lunch favourite');
    }
  }
  for (final s in menu.sections.where((s) => recentSections.contains(s.id))) {
    for (final i in s.items.where(good).where((i) => photoFor(i) != null).take(3)) {
      picks.putIfAbsent(i.id, () => Pick(i, 'Because you like ${s.name.toLowerCase()}'));
    }
  }
  for (final s in menu.sections) {
    for (final i in s.items.where((i) => favourites.contains(i.id) && i.canOrder)) {
      picks.putIfAbsent(i.id, () => Pick(i, 'One of your favourites'));
    }
  }
  return picks.values.take(8).toList();
}

/// The café's highlighted dishes: its own Featured and Popular flags first,
/// then the breakfasts named for the pack (as on scrumvcafe.site).
List<MenuItem> clubFavourites(Menu menu) {
  final all = [for (final s in menu.sections) ...s.items].where((i) => i.canOrder).toList();
  final flagged = all.where((i) => i.featured || i.popular).toList();
  if (flagged.isNotEmpty) return flagged.take(8).toList();
  const pack = [
    'the front row',
    'hooker',
    'scrum half',
    'dbl bacon cheese burger',
    'crispy chicken burger',
    'loaded fries',
    'steak and eggs',
    'halloumi burger',
  ];
  final byName = {for (final i in all) i.name.trim().toLowerCase(): i};
  return [for (final n in pack) ?byName[n]];
}

// ---------------------------------------------------------------------------
// The club's loyalty card
// ---------------------------------------------------------------------------

final loyaltyApiProvider = Provider<LoyaltyApi>((ref) => LoyaltyApi(ref.watch(apiProvider), ref.watch(configProvider).loyaltySlug));

class LoyaltyState {
  const LoyaltyState({this.token, this.card, this.history = const []});
  final String? token;
  final LoyaltyCard? card;
  final List<LoyaltyTxn> history;
  bool get signedIn => token != null;
}

class LoyaltyNotifier extends AsyncNotifier<LoyaltyState> {
  static const _key = 'scrumv_loyalty_token';

  @override
  Future<LoyaltyState> build() async {
    final token = await ref.read(secretStoreProvider).read(_key);
    if (token == null) return const LoyaltyState();
    return _load(token);
  }

  Future<LoyaltyState> _load(String token) async {
    final api = ref.read(loyaltyApiProvider);
    try {
      final card = await api.me(token);
      final history = await api.history(token).catchError((_) => const <LoyaltyTxn>[]);
      return LoyaltyState(token: token, card: card, history: history);
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 403 || e.status == 404) {
        await ref.read(secretStoreProvider).write(_key, null);
        return const LoyaltyState();
      }
      rethrow;
    }
  }

  Future<int> sendCode(String email) => ref.read(loyaltyApiProvider).sendCode(email.trim().toLowerCase());

  /// True when signed in; false when the scheme needs a name first.
  Future<bool> verify(String email, String code, {String? name}) async {
    final token = await ref
        .read(loyaltyApiProvider)
        .verify(email: email.trim().toLowerCase(), code: code.trim(), name: name, platform: defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android');
    if (token == null) return false;
    await ref.read(secretStoreProvider).write(_key, token);
    state = AsyncData(await _load(token));
    return true;
  }

  Future<void> refresh() async {
    final token = state.value?.token;
    if (token == null) return;
    state = AsyncData(await _load(token));
  }

  Future<void> signOut() async {
    final token = state.value?.token ?? await ref.read(secretStoreProvider).read(_key);
    if (token != null) {
      try {
        await ref.read(loyaltyApiProvider).signOut(token);
      } catch (_) {
        // Off this phone regardless: the session lapses on the server anyway.
      }
    }
    await ref.read(secretStoreProvider).write(_key, null);
    state = const AsyncData(LoyaltyState());
  }

  /// Ask for the membership to be deleted, then sign out. Throws what the
  /// server said if it could not be filed, and stays signed in.
  Future<void> deleteMembership() async {
    final token = state.value?.token;
    if (token == null) return;
    await ref.read(loyaltyApiProvider).requestDeletion(token);
    await signOut();
  }
}

final loyaltyProvider = AsyncNotifierProvider<LoyaltyNotifier, LoyaltyState>(LoyaltyNotifier.new);

// ---------------------------------------------------------------------------
// Group basket: this phone's part in one
// ---------------------------------------------------------------------------

final groupApiProvider = Provider<GroupApi>((ref) => GroupApi(ref.watch(apiProvider), ref.watch(configProvider).slug));

class GroupState {
  const GroupState({required this.code, required this.key, required this.name, this.view, this.error});
  final String code;
  final String key;
  final String name;
  final GroupView? view;
  final String? error;
  bool get host => view?.youHost ?? false;
  GroupState copyWith({GroupView? view, String? error, bool clearError = false}) =>
      GroupState(code: code, key: key, name: name, view: view ?? this.view, error: clearError ? null : error ?? this.error);
}

class GroupNotifier extends Notifier<GroupState?> {
  static const _key = 'scrumv_group';
  Timer? _debounce;
  bool _restoring = false;

  @override
  GroupState? build() {
    ref.onDispose(() => _debounce?.cancel());
    _restore();
    // Your basket is your part of the group while it is open.
    ref.listen<List<BasketLine>>(basketProvider, (prev, next) {
      if (state == null || _restoring || !(state!.view?.open ?? true)) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 500), () => _push(next));
    });
    return null;
  }

  Future<void> _restore() async {
    final raw = await ref.read(secretStoreProvider).read(_key);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      state = GroupState(code: j['code'] as String, key: j['key'] as String, name: j['name'] as String? ?? '');
      await refresh(rebuildBasket: true);
    } catch (_) {}
  }

  Future<void> _save() =>
      ref.read(secretStoreProvider).write(_key, state == null ? null : jsonEncode({'code': state!.code, 'key': state!.key, 'name': state!.name}));

  Future<void> start(String name) async {
    final r = await ref.read(groupApiProvider).start(name.trim());
    state = GroupState(code: r.code, key: r.key, name: name.trim());
    await _save();
    await _push(ref.read(basketProvider));
  }

  Future<void> join(String code, String name) async {
    final r = await ref.read(groupApiProvider).join(code.trim().toUpperCase(), name.trim());
    state = GroupState(code: r.code, key: r.key, name: name.trim());
    await _save();
    await _push(ref.read(basketProvider));
  }

  Future<void> refresh({bool rebuildBasket = false}) async {
    final s = state;
    if (s == null) return;
    try {
      final v = await ref.read(groupApiProvider).view(s.code, s.key);
      state = s.copyWith(view: v, clearError: true);
      if (rebuildBasket) await _rebuild(v);
    } on ApiException catch (e) {
      if (e.status == 403 || e.status == 404 || e.status == 410) {
        await forget();
      } else {
        state = s.copyWith(error: e.message);
      }
    }
  }

  /// After a restart: your basket is what you had put in the group.
  Future<void> _rebuild(GroupView v) async {
    final mine = v.me?.items ?? const [];
    if (mine.isEmpty || ref.read(basketProvider).isNotEmpty) return;
    // Straight after a restart the menu may still be on its way: wait for it
    // rather than losing the person's part of the group.
    final Menu menu;
    try {
      menu = ref.read(menuProvider).value ?? await ref.read(menuProvider.future);
    } catch (_) {
      return;
    }
    if (ref.read(basketProvider).isNotEmpty) return;
    _restoring = true;
    try {
      final basket = ref.read(basketProvider.notifier);
      for (final l in mine) {
        final item = menu.item((l['item_id'] as num?)?.toInt() ?? -1);
        if (item == null) continue;
        final plus = ((l['add_ons'] as List?) ?? const []).map((e) => (e as num).toInt()).toSet();
        basket.add(
          BasketLine(
            item: item,
            qty: (l['qty'] as num?)?.toInt() ?? 1,
            addOns: item.addOns.expand((g) => g.options).where((o) => plus.contains(o.plu)).toList(),
            note: l['note'] as String?,
          ),
        );
      }
    } finally {
      _restoring = false;
    }
  }

  Future<void> _push(List<BasketLine> lines) async {
    final s = state;
    if (s == null) return;
    try {
      final v = await ref.read(groupApiProvider).setLines(s.code, s.key, lines.map((l) => l.toJson()).toList());
      state = s.copyWith(view: v, clearError: true);
    } on ApiException catch (e) {
      state = s.copyWith(error: e.message);
      await refresh();
    }
  }

  /// Send any change still waiting, before the host checks out.
  Future<void> flush() async {
    if (state == null) return;
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      await _push(ref.read(basketProvider));
    }
    await refresh();
  }

  Future<void> act(String action) async {
    final s = state;
    if (s == null) return;
    final v = await ref.read(groupApiProvider).act(s.code, s.key, action);
    state = s.copyWith(view: v, clearError: true);
    if (action == 'close') await forget();
  }

  /// Off this phone whatever the server says: a guest whose host has
  /// cancelled, or whose group has gone, must still be able to get out.
  Future<void> leave() async {
    final s = state;
    if (s == null) return;
    try {
      if (!s.host && (s.view?.open ?? true)) await ref.read(groupApiProvider).leave(s.code, s.key);
    } on ApiException catch (e) {
      // No signal: say so and stay, so the person can try again. Anything
      // the server said (gone, closed, not a member) means there is nothing
      // left to leave.
      if (e.offline) rethrow;
    }
    await forget();
  }

  /// The group is finished with on this phone (ordered, closed, expired).
  Future<void> forget() async {
    state = null;
    await _save();
  }
}

final groupProvider = NotifierProvider<GroupNotifier, GroupState?>(GroupNotifier.new);

// ---------------------------------------------------------------------------
// In-app order alerts (owner, 2026-12-13: "In-app alerts only for now")
// ---------------------------------------------------------------------------

class OrderAlert {
  const OrderAlert(this.publicId, this.number, this.title, this.body);
  final String publicId;
  final int number;
  final String title;
  final String body;
}

/// Keeps an eye on this phone's unfinished orders while the app is open, and
/// says when one moves on: accepted, ready, on its way, delivered.
class OrderWatchNotifier extends Notifier<OrderAlert?> {
  final _last = <String, String>{};
  Timer? _timer;
  bool _paused = false;

  static const every = Duration(seconds: 20);

  @override
  OrderAlert? build() {
    ref.onDispose(() => _timer?.cancel());
    Future.microtask(_seed);
    return null;
  }

  Future<void> _seed() async {
    final ids = await ContactMemory.recentOrders();
    for (final id in ids.take(5)) {
      _last.putIfAbsent(id, () => '');
    }
    await _tick(announce: false);
  }

  void watch(String publicId) {
    _last[publicId] = 'placed';
    _schedule();
  }

  /// A tracker on screen has just read this order: no need to ask again,
  /// and no alert for what the person is already looking at.
  void seen(TrackedOrder o) {
    if (!_last.containsKey(o.publicId)) return;
    if (o.finished) {
      _last.remove(o.publicId);
    } else {
      _last[o.publicId] = _stage(o);
    }
  }

  void pause(bool paused) {
    _paused = paused;
    if (!paused) _tick();
  }

  void dismiss() => state = null;

  void _schedule() {
    _timer?.cancel();
    if (_last.isEmpty) return;
    _timer = Timer(every, _tick);
  }

  static String _stage(TrackedOrder o) {
    if (o.status == 'rejected' || o.status == 'cancelled') return o.status;
    if (o.delivery != null && ['out', 'delivered', 'failed'].contains(o.delivery!.state)) return 'd:${o.delivery!.state}';
    return o.status;
  }

  static ({String title, String body})? _words(TrackedOrder o, String stage) => switch (stage) {
    'accepted' => (title: 'Order ${o.number} accepted', body: 'The kitchen is making it now.'),
    'ready' => (title: 'Order ${o.number} is ready', body: o.delivery == null ? 'Come and collect it from the bar.' : 'Waiting for the driver.'),
    'served' when o.delivery == null => (title: 'Order ${o.number} collected', body: 'Enjoy your food!'),
    'd:out' => (
      title: 'Order ${o.number} is on the way',
      body: o.delivery?.driver != null ? '${o.delivery!.driver} is bringing it.' : 'Your driver is on the way.',
    ),
    'd:delivered' => (title: 'Order ${o.number} delivered', body: 'Enjoy your food!'),
    'd:failed' => (title: 'Order ${o.number}: delivery problem', body: o.delivery?.note ?? 'The café will call you.'),
    'rejected' => (title: 'Order ${o.number} was not accepted', body: o.statusNote ?? 'Please call the café.'),
    _ => null,
  };

  Future<void> _tick({bool announce = true}) async {
    if (_paused) return _schedule();
    final api = ref.read(customerApiProvider);
    for (final id in _last.keys.toList()) {
      try {
        final o = await api.track(id);
        final stage = _stage(o);
        final before = _last[id];
        if (o.finished) {
          _last.remove(id);
        } else {
          _last[id] = stage;
        }
        if (announce && before != null && before.isNotEmpty && before != stage) {
          final w = _words(o, stage);
          if (w != null) {
            state = OrderAlert(id, o.number, w.title, w.body);
            HapticFeedback.mediumImpact();
          }
        }
      } on ApiException catch (e) {
        if (e.status == 404) _last.remove(id);
      }
    }
    _schedule();
  }
}

final orderWatchProvider = NotifierProvider<OrderWatchNotifier, OrderAlert?>(OrderWatchNotifier.new);
