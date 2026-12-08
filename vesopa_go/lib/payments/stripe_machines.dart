/// Which of the venue's Stripe readers Vesopa Go can send a payment to.
///
/// Go starts a payment on a Stripe reader from the server
/// (`process_payment_intent`, Stripe's "server-driven" integration), and only
/// some readers take that: the WisePOS E, the S700 and S710, and the
/// sandbox's simulated WisePOS E. An M2, or a phone's own Tap to Pay listed
/// as a reader, answers "This device type does not support the
/// server-driven integration mode" (owner's error, 2026-12-08). So those are
/// never picked, and the Card machine key is hidden when there is none.
library;

import 'package:flutter/foundation.dart';

import '../data/api.dart';

class StripeMachines {
  StripeMachines._();

  static const serverDrivenTypes = {'bbpos_wisepos_e', 'stripe_s700', 'stripe_s710', 'simulated_wisepos_e', 'simulated_stripe_s700'};

  static bool serverDriven(Map<String, dynamic> r) =>
      r['server_driven'] == true || serverDrivenTypes.contains('${r['device_type']}');

  /// true: at least one reader Go can use; false: none; null: not asked yet (or could not ask).
  static final usable = ValueNotifier<bool?>(null);

  /// The venue's Stripe money: 'sandbox' or 'live' (null: not asked yet). In the sandbox, a
  /// paired Vesopa Reader may take the card instead (owner, 2026-12-08).
  static String? environment;

  static Future<void> refresh(TapApi api) async {
    try {
      final r = await api.stripeReaders();
      environment = r['environment'] as String?;
      usable.value = [for (final x in (r['readers'] as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)].any(serverDriven);
    } catch (_) {
      // Not a Stripe venue, or offline: leave it as it was.
    }
  }
}
