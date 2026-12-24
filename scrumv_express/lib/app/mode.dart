import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppMode { customer, restaurant }

/// Which half of the app is showing, remembered on this phone. Null until
/// somebody chooses, so the first screen asks.
class ModeNotifier extends AsyncNotifier<AppMode?> {
  static const _key = 'scrumv_mode';

  @override
  Future<AppMode?> build() async {
    final p = await SharedPreferences.getInstance();
    return switch (p.getString(_key)) {
      'customer' => AppMode.customer,
      'restaurant' => AppMode.restaurant,
      _ => null,
    };
  }

  Future<void> choose(AppMode m) async {
    state = AsyncData(m);
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, m.name);
  }

  Future<void> toggle() => choose(state.value == AppMode.restaurant ? AppMode.customer : AppMode.restaurant);
}

final modeProvider = AsyncNotifierProvider<ModeNotifier, AppMode?>(ModeNotifier.new);
