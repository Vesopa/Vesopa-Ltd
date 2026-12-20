import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'orders.dart';

/// What this phone keeps for the person, on this phone only: their details for
/// the next checkout (only if they ticked "Remember my details"), and the
/// orders placed from it, so they can be tracked and found again. Nothing here
/// is sent anywhere except with an order they place.
class MyDetails {
  const MyDetails({this.name = '', this.phone = '', this.address, this.remember = true});

  factory MyDetails.fromJson(Map<String, dynamic> j) => MyDetails(
    name: (j['name'] as String?) ?? '',
    phone: (j['phone'] as String?) ?? '',
    address: j['address'] is Map<String, dynamic> ? Address.fromJson(j['address'] as Map<String, dynamic>) : null,
  );

  final String name;
  final String phone;
  final Address? address;
  final bool remember;

  Map<String, dynamic> toJson() => {'name': name, 'phone': phone, if (address != null) 'address': address!.toJson()};
}

class DetailsNotifier extends AsyncNotifier<MyDetails> {
  static const _key = 'drop_details';

  @override
  Future<MyDetails> build() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return const MyDetails();
    try {
      return MyDetails.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const MyDetails();
    }
  }

  Future<void> save(MyDetails d) async {
    final p = await SharedPreferences.getInstance();
    if (d.remember) {
      await p.setString(_key, jsonEncode(d.toJson()));
    } else {
      await p.remove(_key);
    }
    state = AsyncData(d);
  }

  Future<void> forget() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_key);
    state = const AsyncData(MyDetails(remember: false));
  }
}

final detailsProvider = AsyncNotifierProvider<DetailsNotifier, MyDetails>(DetailsNotifier.new);

class MyOrdersNotifier extends AsyncNotifier<List<MyOrder>> {
  static const _key = 'drop_orders';
  static const keep = 50;

  @override
  Future<List<MyOrder>> build() async {
    final p = await SharedPreferences.getInstance();
    try {
      final list = jsonDecode(p.getString(_key) ?? '[]') as List;
      return [for (final o in list) MyOrder.fromJson(o as Map<String, dynamic>)];
    } catch (_) {
      return const [];
    }
  }

  Future<void> add(MyOrder o) async {
    final now = [o, ...(state.value ?? const <MyOrder>[]).where((x) => x.publicId != o.publicId)].take(keep).toList();
    state = AsyncData(now);
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode([for (final x in now) x.toJson()]));
  }
}

final myOrdersProvider = AsyncNotifierProvider<MyOrdersNotifier, List<MyOrder>>(MyOrdersNotifier.new);
